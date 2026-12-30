-- @noindex

local is_new_value, filename, sectionID, cmdID, mode, resolution, val, contextstr = reaper.get_action_context()

local function setToolbarState(isActive)
    -- Set the command state to 1 for active, 0 for inactive
    reaper.SetToggleCommandState(0, cmdID, isActive and 1 or 0)
    reaper.RefreshToolbar(0) -- Refresh the toolbar to update the icon
end
local function exit()
    reaper.DeleteExtState("articulationMap", "scriptThatIsOpen", true)
    setToolbarState(false)
    -- The surfaces go back to the selected track. Left behind, a preview would still be in
    -- front of them with nothing left to answer a click. See live_preview.lua.
    require("live_preview").withdraw()
    -- And the script the preview was standing in for goes back on. Closing the window with
    -- the preview up otherwise left the track silent, with no sign of why.
    if type(releaseLivePreviewBypass) == "function" then releaseLivePreviewBypass() end
    -- A delay measurement under way is called off, and the track it borrowed handed back:
    -- left, the probes stay on the track and the edit cursor where the measuring put it.
    if type(stopDelayMeasurement) == "function" then stopDelayMeasurement() end
    -- And an articulation being played, on its own or as part of Play all, let go: left, its
    -- note sounds on with nothing to end it, and the script it went round stays bypassed.
    if type(stopPlayAll) == "function" then stopPlayAll(true) end
    if type(releaseAudition) == "function" then releaseAudition(true) end
    -- And a reading of the screen still waited for, called off: Windows' snip is watched
    -- by a program of its own, which would otherwise go on watching the clipboard after
    -- the window had gone, and keep the next picture copied to it.
    if ocrJob then require("ocr_capture").cancel(ocrJob) end
end

local inDevMappings = {
    --["Position (Legato)"] = true,
    --["Trills Trigger"] = true,
    -- Live Articulation ships: the exporter writes it, the reader reads it back, and the
    -- surfaces press and release it. So do Filter Channel and Filter Pitch now: the
    -- generated script tests the channel and the pitch a note arrived on.
    -- Notation is not held back here any more: the column is retired outright, so there is
    -- no button left to disable. See features.lua and the Notation tab.
    --["Notation"] = true,
    --["Undo"] = true,
    --["Redo"] = true,
    --["Filter Velocity"] = true,
    --["Transpose"] = true, -- would need to keep track of notes, to know proper note off
}

seperator = package.config:sub(1,1)  -- path separator: '/' on Unix, '\\' on Windows
scriptPath = debug.getinfo(1, 'S').source:match("@(.*[/\\])")
scriptPathSubfolder = scriptPath .. "Functions" .. seperator  

local functionsFilePath = ""
local functionsFileExtension = ""
-- Whether this is a development machine, which decides where the modules are loaded from
-- and must not change afterwards -- the require path is settled here and once.
local devModeReal = scriptPath:match("jesperankarfeldt") ~= nil

-- What the UI goes by, which is a different question. On a development machine this can be
-- switched off in App settings to see the Creator as everybody else sees it: the dev-only
-- tabs, columns and buttons go, and nothing about which files are loaded changes. Set
-- properly once appSettings has been read, further down.
local devMode = devModeReal

if devModeReal then
    local devFilesPath = reaper.GetResourcePath() .. "/Scripts/Saxmand-ReaPack-Private/Articulation Scripts/Functions/"
    package.path = package.path .. ";" .. devFilesPath .. "?.lua"
else
    package.path = package.path .. ";" .. scriptPathSubfolder .. "?.dat"
end

package.path = package.path .. ";" .. scriptPathSubfolder .. "?.lua"
package.path = package.path .. ";" .. scriptPathSubfolder .. "Helpers" .. seperator  .. "?.lua"
-- The readers for other programs' articulation maps, kept together in one folder:
-- Cubase, Reaticulate, Cakewalk, Digital Performer, Studio One, Dorico and Logic.
package.path = package.path .. ";" .. scriptPathSubfolder .. "Importers" .. seperator  .. "?.lua"



if not require("dependencies").main() then return end
json = require("json")
require("pathes")
local export = require("export")
local file_handling = require("file_handling")
local mapping_handling = require("mapping_handling")
local features = require("features")
-- Every key the Creator answers to, what the user has made of them, and the window they are
-- changed in. Global, as the Creator is near the number of locals one chunk can have.
key_commands = require("key_commands")
-- Showing the map as one of its surfaces instead of as a table. The map being edited
-- is on no track and may never have been written out, which is what it is for.
local surface_preview = require("surface_preview")
local dynamic_layers = require("dynamic_layers")
-- Writes to the articulation script go through this, so a track in Touch, Write or
-- Latch does not get an automation lane for them. See automation_guard.lua.
local automation_guard = require("automation_guard")
-- One slot each, for the two columns that give an articulation one: the Stream Deck
-- button and the keyboard key.
local unique_slots = require("unique_slots")
-- Laying a whole column of keyboard triggers out in the order the keys sit on the
-- keyboard, which is a different question from filling in the gaps.
local keyboard_fill = require("keyboard_fill")
local articulation_icons = require("articulation_icons")
-- Which articulation a note of a given length should get. The Creator only uses the
-- half of it that guesses the Auto articulation column in; the script side reads the
-- same module, so a guess made here and a choice made there agree.
local auto_articulation = require("auto_articulation")
-- The lengths and the words, drawn. Shared with the surfaces' Options, which show the
-- same four rows.
local auto_articulation_ui = require("auto_articulation_ui")
local articulation_colors = require("articulation_colors")
local musicxml = require("musicxml")
local addMap = require("add_script_to_instrument")
local buttons = require("special_buttons")
local midi_note_names = require("midi_note_names")
local articulation_scripts_library = require("articulation_scripts_library")
local json_text = require("json_text")
-- For putting this table in front of the articulation surfaces while Live preview is on.
local live_preview = require("live_preview")
local modern_ui = require("modern_ui")
local ocr_capture = require('ocr_capture')
track_depending_on_selection = require("track_depending_on_selection")
-- Finding an articulation's delay by playing it and listening. Dev only, and softly: the
-- probe it leans on is not part of the package yet, so a copy of this file reaching a user
-- must not take the Creator down with it on the way past.
--
-- Loaded off devModeReal and handed to delay_measure only while the switch is on, so
-- switching dev mode off in App settings takes its buttons with it -- every one of them asks
-- whether the module is there, and none of them has to know about the switch.
local delay_measure
local delay_measure_dev
if devModeReal then
    local loaded, module = pcall(require, "delay_measure")
    delay_measure_dev = loaded and module or nil
    delay_measure = delay_measure_dev
end

-- The notation grid. Unlike delay_measure this one is safe to ship -- it needs nothing the
-- package does not already carry -- but the tab that draws it is not finished, so it is read
-- the same guarded way and the tab says so when it is not there.
local notation_grid
do
    local loaded, module = pcall(require, "notation_grid")
    notation_grid = loaded and module or nil
end

-- The instrument's dynamics, which is the Notation tab's other half. Read the same guarded
-- way and for the same reason.
local notation_dynamics
do
    local loaded, module = pcall(require, "notation_dynamics")
    notation_dynamics = loaded and module or nil
end

-- What the map says its dynamics are: nine levels down the side, and a column per thing that
-- carries them -- the note's velocity, and a CC per lane the library listens to.
--
-- A score says "mf"; MIDI says a number. This is the table between the two, and it is read
-- in both directions: importing a score writes the numbers into the lanes, and generating
-- markings from a part reads them back out. Which is why the numbers are set per level rather
-- than worked out from a curve -- CC1=64 is mf on one library and mp on the next, and only
-- the person with the library in front of them knows which.
--
-- Everything about what a level IS, and what a row covers, is in notation_dynamics. This
-- draws it.
--
-- Nothing here is undoable, by the same rule as the grid next door: the Creator's undo
-- carries the rows and the mapping, and instrumentSettings has never been part of it.
-- Committing a snapshot here would push an entry that restores neither, and cmd+Z would then
-- quietly undo whatever row edit came before instead.
local addDynamicCC = 11
local function notationDynamicsPanel()
    if not notation_dynamics then
        reaper.ImGui_TextColored(ctx, colorGrey,
            "notation_dynamics.lua is missing, so the dynamics cannot be drawn.")
        return
    end

    local isSet = notation_dynamics.isSet(instrumentSettings)
    local dynamics = notation_dynamics.of(instrumentSettings)

    -- Anything typed in here is the map saying something of its own, so the standard table
    -- stops being what it is read by. Taken on the first change rather than on opening the
    -- tab, so looking is not editing.
    local function mine()
        if not isSet then
            instrumentSettings = instrumentSettings or {}
            instrumentSettings.dynamics = dynamics
            dynamics.standard = nil
            isSet = true
        end
        return dynamics
    end

    reaper.ImGui_TextColored(ctx, colorGrey, isSet
        and "What this instrument plays at each dynamic."
        or ((notation_dynamics.hasStoredDefault() and "Nothing set -- these are your default numbers"
                or "Nothing set -- these are the standard numbers")
            .. ", and changing any of them makes them this map's own."))
    if reaper.ImGui_IsItemHovered(ctx) then
        setToolTipFunc(
            "Used two ways.\n\n" ..
            "Importing a score: a dynamic marking becomes these numbers in the lanes.\n\n" ..
            "Going the other way: a part that was played is read back as dynamic markings, " ..
            "so a CC1 lane turns into f, mp, a crescendo with a length, and so on.\n\n" ..
            "A map that says nothing is read with the standard numbers -- the ones the " ..
            "Dorico importer has always used -- so this works on a script that has never been here.")
    end

    local rows = notation_dynamics.rowsOf(dynamics)
    if #rows == 0 then
        reaper.ImGui_TextColored(ctx, colorGrey, "No rows.")
        return
    end

    reaper.ImGui_Spacing(ctx)

    --------------------------------------------------------------------
    -- The grid: a level a line, a row a column
    --------------------------------------------------------------------
    local tableFlags = reaper.ImGui_TableFlags_Borders()
        | reaper.ImGui_TableFlags_RowBg()
        | reaper.ImGui_TableFlags_SizingFixedFit()
    if reaper.ImGui_BeginTable(ctx, "notationDynamicsGrid", 1 + #rows, tableFlags) then
        reaper.ImGui_TableSetupColumn(ctx, "Dynamic", reaper.ImGui_TableColumnFlags_WidthFixed(), 110)
        for _, row in ipairs(rows) do
            reaper.ImGui_TableSetupColumn(ctx, notation_dynamics.rowLabel(row),
                reaper.ImGui_TableColumnFlags_WidthFixed(), 80)
        end
        reaper.ImGui_TableHeadersRow(ctx)

        for _, level in ipairs(notation_dynamics.LEVELS) do
            reaper.ImGui_TableNextRow(ctx)
            reaper.ImGui_TableNextColumn(ctx)

            -- Which dynamics the instrument actually has. A library sampled in three layers
            -- has three, and offering a score nine of them means six that play the same
            -- samples.
            local on = notation_dynamics.isEnabled(dynamics, level)
            if reaper.ImGui_Checkbox(ctx, notation_dynamics.LABELS[level] .. "##dyn" .. level, on) then
                notation_dynamics.setEnabled(mine(), level, not on)
            end
            if reaper.ImGui_IsItemHovered(ctx) then
                setToolTipFunc(level == "n"
                    and "Niente -- nothing at all. Off unless the library has a silent layer:\na level that is on and shares its number with the one above\nis a level the score can never be given."
                    or ("Whether this instrument has a " .. notation_dynamics.LABELS[level] ..
                        ".\n\nOff means no score marking and no generated marking will ever\nname it, and no row carries a number for it."))
            end

            for rowIndex, row in ipairs(rows) do
                reaper.ImGui_TableNextColumn(ctx)
                if not on then
                    reaper.ImGui_TextColored(ctx, colorGrey, "--")
                elseif not notation_dynamics.rowCovers(dynamics, row, level) then
                    -- Outside the row's span, which is how "CC11 only at the top" is said.
                    reaper.ImGui_TextColored(ctx, colorGrey, ".")
                    if reaper.ImGui_IsItemHovered(ctx) then
                        setToolTipFunc(notation_dynamics.rowLabel(row) ..
                            " says nothing about this dynamic -- it is outside its range.\nWiden the range under the table.")
                    end
                elseif row.kind == "velocity" and notation_dynamics.velocityLinked(dynamics)
                        and #notation_dynamics.ccRows(dynamics) > 0 then
                    -- Linked: the main CC's number, shown and not typed.
                    reaper.ImGui_TextColored(ctx, colorGrey,
                        tostring(notation_dynamics.valueFor(dynamics, row, level) or 0))
                    if reaper.ImGui_IsItemHovered(ctx) then
                        setToolTipFunc("Velocity is linked to the main CC, so this is its number.\nUntick the link under the table to set velocities of their own.")
                    end
                else
                    local value = notation_dynamics.valueFor(dynamics, row, level) or 0
                    reaper.ImGui_SetNextItemWidth(ctx, 70)
                    local changed, newValue = reaper.ImGui_DragInt(ctx,
                        "##dynValue" .. rowIndex .. level, value, 0.5, 0, 127)
                    if changed then
                        notation_dynamics.setValue(mine(), row, level, newValue)
                    end
                    if reaper.ImGui_IsItemHovered(ctx) then
                        setToolTipFunc("What " .. notation_dynamics.rowLabel(row) .. " is at " ..
                            notation_dynamics.LABELS[level] .. ".\n\nRead both ways: a score asking for " ..
                            notation_dynamics.LABELS[level] .. " is written as this, and a lane\nsitting nearest this is read back as " ..
                            notation_dynamics.LABELS[level] .. ".")
                    end
                end
            end
        end

        reaper.ImGui_EndTable(ctx)
    end

    do
        local linked = notation_dynamics.velocityLinked(dynamics)
        local main = notation_dynamics.ccRows(dynamics)[1]
        if reaper.ImGui_Checkbox(ctx, "Link velocity to the main CC" ..
                (main and (" (" .. notation_dynamics.rowLabel(main) .. ")") or ""), linked) then
            notation_dynamics.setVelocityLinked(mine(), not linked)
        end
        if reaper.ImGui_IsItemHovered(ctx) then
            setToolTipFunc("Velocity goes by the first CC row's numbers instead of its own.\n\n" ..
                "For a library where velocity and the main CC mean the same thing:\n" ..
                "one column to keep right instead of two. Read both ways -- the\n" ..
                "velocities a conversion sets, and the dynamics read back off notes.")
        end
    end

    --------------------------------------------------------------------
    -- What each row covers, and the numbers across it
    --------------------------------------------------------------------
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_TextColored(ctx, colorGrey, "Range of each row")
    if reaper.ImGui_IsItemHovered(ctx) then
        setToolTipFunc(
            "The part of the dynamic spectrum a row speaks about.\n\n" ..
            "A CC1 recorded across every layer covers all of it. A CC11 that only\n" ..
            "opens up at the loud end covers F to FFF, and says nothing below that.\n\n" ..
            "Velocity is its own answer and the CC rows vote: where two CC rows\n" ..
            "cover a level the louder reading wins, and velocity is only read\n" ..
            "where no lane said anything.")
    end

    local levels = notation_dynamics.LEVELS
    for rowIndex, row in ipairs(rows) do
        reaper.ImGui_PushID(ctx, "dynRow" .. rowIndex)

        reaper.ImGui_AlignTextToFramePadding(ctx)
        reaper.ImGui_Text(ctx, notation_dynamics.rowLabel(row))
        reaper.ImGui_SameLine(ctx, 110)

        for _, which in ipairs({ "from", "to" }) do
            reaper.ImGui_SetNextItemWidth(ctx, 70)
            local at = row[which]
            if reaper.ImGui_BeginCombo(ctx, "##" .. which,
                notation_dynamics.LABELS[at] or tostring(at)) then
                for _, level in ipairs(levels) do
                    if reaper.ImGui_Selectable(ctx, notation_dynamics.LABELS[level],
                        level == at) then
                        mine()
                        row[which] = level
                    end
                end
                reaper.ImGui_EndCombo(ctx)
            end
            reaper.ImGui_SameLine(ctx)
        end

        if reaper.ImGui_Button(ctx, "Spread evenly") then
            notation_dynamics.spread(mine(), row, 0, 127)
        end
        if reaper.ImGui_IsItemHovered(ctx) then
            setToolTipFunc("Lays 0 to 127 evenly across the levels this row covers.\n\n" ..
                "A starting point to type over, not an answer: an even spread is a guess\n" ..
                "about the library, and the numbers are what you know and it does not.")
        end

        if row.kind ~= "velocity" then
            reaper.ImGui_SameLine(ctx)
            if reaper.ImGui_Button(ctx, "Remove") then
                notation_dynamics.removeRow(mine(), row)
            end
        end

        reaper.ImGui_PopID(ctx)
    end

    --------------------------------------------------------------------
    -- Another lane
    --------------------------------------------------------------------
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_SetNextItemWidth(ctx, 90)
    local ccChanged, ccValue = reaper.ImGui_InputInt(ctx, "##addDynamicCC", addDynamicCC)
    if ccChanged then
        addDynamicCC = math.max(0, math.min(127, ccValue))
    end
    reaper.ImGui_SameLine(ctx)
    if reaper.ImGui_Button(ctx, "Add CC row") then
        -- Nil back means the map already has that CC. Two rows for one lane would be two
        -- answers to one question with no way to tell them apart.
        if not notation_dynamics.addCC(mine(), addDynamicCC) then
            reaper.ImGui_OpenPopup(ctx, "dynamicCCAlready")
        end
    end
    if reaper.ImGui_IsItemHovered(ctx) then
        setToolTipFunc("Another lane the library listens to for dynamics.\n\n" ..
            "CC1 is the usual one. CC11 beside it is the other common pair, and\n" ..
            "giving it a range of only the top or the bottom is how a library that\n" ..
            "uses it for the loud end alone is described.")
    end
    if reaper.ImGui_BeginPopup(ctx, "dynamicCCAlready") then
        reaper.ImGui_Text(ctx, "CC" .. addDynamicCC .. " already has a row.")
        reaper.ImGui_EndPopup(ctx)
    end

    if isSet then
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_Button(ctx, "Back to standard") then
            instrumentSettings.dynamics = nil
        end
        if reaper.ImGui_IsItemHovered(ctx) then
            setToolTipFunc("Forgets this map's own numbers and accent rules, so it is read with\n" ..
                "the default again -- yours, where you have stored one -- and stores\n" ..
                "nothing, so a map that has been in and out of this tab is no bigger for it.")
        end
    end

    --------------------------------------------------------------------
    -- The accents: fp, sfz and the rest
    --------------------------------------------------------------------
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_Separator(ctx)
    reaper.ImGui_Spacing(ctx)
    local accentsSet = notation_dynamics.accentsSet(dynamics)
    reaper.ImGui_TextColored(ctx, colorGrey, accentsSet
        and "Accents -- this map's own rules."
        or "Accents -- the default rules, and changing any of them makes them this map's own.")
    if reaper.ImGui_IsItemHovered(ctx) then
        setToolTipFunc(
            "What fp, sfz and the rest do when a score's dynamics are written out as CC.\n\n" ..
            "An accent is not a level the part stays at. It hits something, holds it,\n" ..
            "falls away and settles -- and each of those is set here per marking.\n\n" ..
            "Untick one and it is left alone: the conversion names it and plays nothing.")
    end

    if reaper.ImGui_BeginTable(ctx, "notationAccentGrid", 5, tableFlags) then
        reaper.ImGui_TableSetupColumn(ctx, "Marking", reaper.ImGui_TableColumnFlags_WidthFixed(), 170)
        reaper.ImGui_TableSetupColumn(ctx, "Hits", reaper.ImGui_TableColumnFlags_WidthFixed(), 130)
        reaper.ImGui_TableSetupColumn(ctx, "Held (beats)", reaper.ImGui_TableColumnFlags_WidthFixed(), 110)
        reaper.ImGui_TableSetupColumn(ctx, "Falls over (beats)", reaper.ImGui_TableColumnFlags_WidthFixed(), 110)
        reaper.ImGui_TableSetupColumn(ctx, "Settles", reaper.ImGui_TableColumnFlags_WidthFixed(), 150)
        reaper.ImGui_TableHeadersRow(ctx)

        for _, token in ipairs(notation_dynamics.ACCENTS) do
            local rule = notation_dynamics.accentRule(dynamics, token)
            reaper.ImGui_PushID(ctx, "accent" .. token)
            reaper.ImGui_TableNextRow(ctx)

            reaper.ImGui_TableNextColumn(ctx)
            if reaper.ImGui_Checkbox(ctx, notation_dynamics.accentLabel(token), rule.on) then
                notation_dynamics.setAccent(mine(), token, "on", not rule.on)
            end
            if reaper.ImGui_IsItemHovered(ctx) then
                setToolTipFunc(token == notation_dynamics.NOTE_ACCENT
                    and "The accent drawn over a note, read off the notes themselves.\n\nTicked, it is played as a short change in dynamic by this rule. Untick it\nfor a library whose accents are an articulation of their own and want\nno help from the lane."
                    or ("Whether this instrument plays " .. token .. " at all."))
            end

            if not rule.on then
                for _ = 1, 4 do
                    reaper.ImGui_TableNextColumn(ctx)
                    reaper.ImGui_TextColored(ctx, colorGrey, "--")
                end
            else
                reaper.ImGui_TableNextColumn(ctx)
                reaper.ImGui_SetNextItemWidth(ctx, 120)
                if reaper.ImGui_BeginCombo(ctx, "##hit", notation_dynamics.accentChoiceLabel(rule.hit)) then
                    for _, choice in ipairs(notation_dynamics.ACCENT_HITS) do
                        if reaper.ImGui_Selectable(ctx, notation_dynamics.accentChoiceLabel(choice),
                                choice == rule.hit) then
                            notation_dynamics.setAccent(mine(), token, "hit", choice)
                        end
                    end
                    reaper.ImGui_EndCombo(ctx)
                end
                if reaper.ImGui_IsItemHovered(ctx) then
                    setToolTipFunc("What the accent goes to: a dynamic of its own, or so many\n" ..
                        "levels above wherever the part is standing when it comes.\n\n" ..
                        "A half level is halfway between two levels' numbers: an accent\n" ..
                        "that is heard without being a whole dynamic louder.")
                end

                for _, key in ipairs({ "hold", "fall" }) do
                    reaper.ImGui_TableNextColumn(ctx)
                    reaper.ImGui_SetNextItemWidth(ctx, 100)
                    local changed, value = reaper.ImGui_SliderDouble(ctx, "##" .. key,
                        tonumber(rule[key]) or 0, 0, 2, "%.2f")
                    if changed then
                        notation_dynamics.setAccent(mine(), token, key, value)
                    end
                    if reaper.ImGui_IsItemHovered(ctx) then
                        setToolTipFunc(key == "hold"
                            and "Beats the hit is held before it starts to fall. 0 falls at once."
                            or "Beats it takes to get from the hit to where it settles. 0 drops at once.")
                    end
                end

                reaper.ImGui_TableNextColumn(ctx)
                reaper.ImGui_SetNextItemWidth(ctx, 140)
                if reaper.ImGui_BeginCombo(ctx, "##settle", notation_dynamics.accentChoiceLabel(rule.settle)) then
                    for _, choice in ipairs(notation_dynamics.ACCENT_SETTLES) do
                        if reaper.ImGui_Selectable(ctx, notation_dynamics.accentChoiceLabel(choice),
                                choice == rule.settle) then
                            notation_dynamics.setAccent(mine(), token, "settle", choice)
                        end
                    end
                    reaper.ImGui_EndCombo(ctx)
                end
                if reaper.ImGui_IsItemHovered(ctx) then
                    setToolTipFunc("Where the part is once the accent is over: back where it was,\n" ..
                        "so many levels under the hit, or a dynamic of its own -- which\n" ..
                        "is then where the part stays until the score says otherwise.")
                end
            end
            reaper.ImGui_PopID(ctx)
        end
        reaper.ImGui_EndTable(ctx)
    end

    do
        -- The > on a note, by the kind of note it is on.
        local noteRule = notation_dynamics.accentRule(dynamics, notation_dynamics.NOTE_ACCENT)
        if noteRule.on then
            reaper.ImGui_AlignTextToFramePadding(ctx)
            reaper.ImGui_TextColored(ctx, colorGrey, "> is also played on:")
            for _, kind in ipairs({ { "onLegato", "notes under a slur",
                    "Whether an accent on a note under a slur is played. Untick for a\nlegato patch that has no attack to push." },
                    { "onShort", "staccato notes",
                    "Whether an accent on a staccato or staccatissimo note is played.\nUntick where a short note is all attack already." } }) do
                reaper.ImGui_SameLine(ctx)
                if reaper.ImGui_Checkbox(ctx, kind[2] .. "##accent" .. kind[1], noteRule[kind[1]]) then
                    notation_dynamics.setAccent(mine(), notation_dynamics.NOTE_ACCENT, kind[1],
                        not noteRule[kind[1]])
                end
                if reaper.ImGui_IsItemHovered(ctx) then setToolTipFunc(kind[3]) end
            end
        end
    end

    if accentsSet then
        if reaper.ImGui_Button(ctx, "Accents back to default") then
            notation_dynamics.resetAccents(dynamics)
        end
        if reaper.ImGui_IsItemHovered(ctx) then
            setToolTipFunc("Forgets this map's own accent rules and leaves its numbers alone.")
        end
    end

    --------------------------------------------------------------------
    -- The person's own default, for every map that sets nothing
    --------------------------------------------------------------------
    reaper.ImGui_Spacing(ctx)
    reaper.ImGui_Separator(ctx)
    reaper.ImGui_Spacing(ctx)
    local hasOwnDefault = notation_dynamics.hasStoredDefault()
    if reaper.ImGui_Button(ctx, "Store as default") then
        notation_dynamics.storeDefault(dynamics)
    end
    if reaper.ImGui_IsItemHovered(ctx) then
        setToolTipFunc("Keeps this page -- the dynamics, the numbers and the accent rules -- as the\n" ..
            "default: what every map with nothing set of its own is read with.\n\n" ..
            "Kept with you, not in a script, so it is the same in every map you open.")
    end
    reaper.ImGui_SameLine(ctx)
    local nothingToRestore = not hasOwnDefault and not isSet
    if nothingToRestore then reaper.ImGui_BeginDisabled(ctx) end
    if reaper.ImGui_Button(ctx, "Restore factory default") then
        notation_dynamics.forgetDefault()
        if instrumentSettings then instrumentSettings.dynamics = nil end
    end
    if nothingToRestore then reaper.ImGui_EndDisabled(ctx) end
    if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled()) then
        setToolTipFunc(nothingToRestore
            and "This page is already the factory default."
            or ("Forgets the default you stored, and this map's own numbers and accent rules,\n" ..
                "so this map -- and every map that sets nothing -- is read with the\n" ..
                "numbers and accent rules the scripts come with."))
    end
    if hasOwnDefault then
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_TextColored(ctx, colorGrey, "A default of your own is stored.")
    end
end

local get_articulation_scripts = require("get_articulation_scripts").get_articulation_scripts


local embed_ui = require("embed_ui")
local columnsToNotUseLanes = mapping_handling.columnsToNotUseLanes()

local undo_redo = require("undo_redo")
local reabank_converter = require("reabank_converter")
-- One reader per format, each in Functions/Importers and each describing itself.
--
-- Required into named locals first, and the list built from those: require answers two
-- values in Lua 5.4, the module and the file it came from, and the last call in a table
-- constructor expands to both -- a trailing comma does not stop it. Listing the calls
-- directly put the path of the last one in the table as a seventh entry, and the loop
-- below then indexed a string for its ext and wrote mapFormats[nil].
local cubase_map = require("cubase_map")
local cakewalk_map = require("cakewalk_map")
local digital_performer_map = require("digital_performer_map")
local studio_one_map = require("studio_one_map")
local dorico_map = require("dorico_map")
local logic_map = require("logic_map")
local mapReaders = {
    cubase_map, cakewalk_map, digital_performer_map, studio_one_map, dorico_map, logic_map,
}

-- Load the keyboard tables
--local keyboard_tables = require(scriptPath .."/Functions/Helpers/keyboard_tables")
local keyboard_tables = require("keyboard_tables")
local kt = keyboard_tables.getKeyboardTables()
local keyboardTableXY = kt.xy
local keyboardTableKeys = kt.keys
local keyboardTableKeysOrder = kt.keysOrder 
-- The keys as they are laid out, row by row, which is what auto fill walks.
local keyboardTableRows = kt.table
-- What a slot is, for the two columns that give an articulation one. The Stream Deck's
-- are the counting numbers; the keyboard's are the keys this layout has, in the order it
-- lays them out.
local keyboardSlots = unique_slots.keys(keyboardTableKeysOrder)

function deepcopy(orig, copies)
  copies = copies or {}
  if type(orig) ~= 'table' then
    return orig
  elseif copies[orig] then
    return copies[orig]  -- handle circular references
  end

  local copy = {}
  copies[orig] = copy
  for k, v in next, orig, nil do
    copy[deepcopy(k, copies)] = deepcopy(v, copies)
  end
  setmetatable(copy, deepcopy(getmetatable(orig), copies))
  return copy
end

function GenerateSpectrumColors(count, saturation, value)
  local colors = {}
  saturation = saturation or 1
  value = value or 1

  for i = 1, count do
    local hue = (i - 1) / count
    local r, g, b = reaper.ImGui_ColorConvertHSVtoRGB(hue, saturation, value)
    local R = math.floor(r * 255 + 0.5)
    local G = math.floor(g * 255 + 0.5)
    local B = math.floor(b * 255 + 0.5)
    local A = 255
    local color = (R << 24) | (G << 16) | (B << 8) | A
    table.insert(colors, color)
  end

  return colors
end

local colors = GenerateSpectrumColors(10)


function readLicense()
    -- LICENSE
    local license = require("check_license")
    
    local email, code = license.registered_license()

    if email and code then
        --reaper.SetExtState("ArticualtionScripts", "LicenseCode", "reset", false)
        
        if license.verify_code(email, code) then        
            return true
        else
            license.openLicenseWindow(true)
            return false
        end        
    else            
        if not license.check_articulation_script_list() then
            license.openLicenseWindow(true)
            return false
        else
            return true
        end        
    end
end

readLicense()

-- Load pathes
--require(scriptPath .."/Functions/pathes")


default_settings = require("default_settings")

--- SETTINGS STUFF

saveAppSettings = default_settings.saveAppSettings

appSettings = default_settings.getAppSettings()

-- The keys the user has changed, kept with the rest of the settings and saved with them. A
-- function rather than the table, as appSettings is read in again now and then.
key_commands.use(function()
    if type(appSettings.keyCommands) ~= "table" then appSettings.keyCommands = {} end
    return appSettings.keyCommands
end, function() saveAppSettings() end)

-- The dev switch, now that there are settings to read it out of. Only a development machine
-- can be in dev mode at all, so the setting can only ever take it away.
local function applyDevMode()
    devMode = devModeReal and not appSettings.devModeHidden
    delay_measure = devMode and delay_measure_dev or nil
end
applyDevMode()


-------------------------------------------------
------------------ HELPERS ----------------------
-------------------------------------------------
local function batchUpdateAlljsfxInSession()    
    local store = deepcopy({tableInfo = tableInfo, mapName = mapName, instrumentSettings = instrumentSettings, mapping = mapping,
                            layerInfo = layerInfo, columnNames = columnNames, columnOptions = columnOptions})
    -- Whether the map on screen has anything unsaved in it is part of what it is. The
    -- loop below resets the Creator and reads every script in the session through it,
    -- which leaves the mark on whichever of them came last -- so it is put aside with the
    -- rest and put back with them. Without this an untouched map came back reading as
    -- changed, which is a popup asking to save something nobody touched.
    local savedBefore = savedMapSignature
    
    local alreadyUpdated = {}                    
    local trackCount = reaper.CountTracks(0)
    for t = 0, trackCount - 1 do
        local track = reaper.GetTrack(0, t)        
        local fx_index, fx_name = track_depending_on_selection.findArticulationScript(track)
        if fx_index and fx_name and not alreadyUpdated[fx_name] then
            resetCreator()
            if importTable(articulationScriptsPath .. seperator .. fx_name .. ".jsfx") then 
                addMap.updateMapOnInstrumentsWithMap(fx_name) 
                alreadyUpdated[fx_name] = true
            end
        end
    end
    resetCreator()
    tableInfo = store.tableInfo
    mapName = store.mapName
    instrumentSettings = store.instrumentSettings
    mapping = store.mapping
    -- resetCreator empties these, and they belong to the map as much as the rows do: a
    -- batch update used to hand the map back with its layer names, column names and
    -- column options gone.
    layerInfo = store.layerInfo
    columnNames = store.columnNames
    columnOptions = store.columnOptions
    savedMapSignature = savedBefore
end



local function changeArticulationScriptEmbedUiTextSize(bigger)
    local sameSize
    local trackCount = reaper.CountSelectedTracks(0)
    for t = 0, trackCount - 1 do
        local track = reaper.GetSelectedTrack(0, t)
        local fxAmount = reaper.TrackFX_GetCount(track) 
        for i = 0, fxAmount - 1 do
            local ret, fxName = reaper.TrackFX_GetFXName(track, i)
            if ret and fxName:match("Articulation Script") ~= nil then
                local numParams = reaper.TrackFX_GetNumParams(track, i)
                for p = 0, numParams - 1 do 
                    local ret, paramName = reaper.TrackFX_GetParamName(track, i, p) 
                    if ret and paramName == "Text Size" then
                        local size, sizeMin, sizeMax = reaper.TrackFX_GetParam(track, i, p) 
                        if size then
                            if shift then
                                if not sameSize then sameSize = size end
                                size = sameSize
                            end
                            
                            if bigger then 
                                if size < sizeMax then
                                    automation_guard.setParam(track, i, p, size + 1)
                                end
                            else
                                if size > sizeMin then
                                    automation_guard.setParam(track, i, p, size - 1)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
end

local function getFirstArticulationMapFX()
    local track = reaper.GetSelectedTrack(0, 0)
    if track then
        fxAmount = reaper.TrackFX_GetCount(track)
        for i = 0, fxAmount - 1 do
            _, fxName = reaper.TrackFX_GetFXName(track, i)
            if fxName:match("Articulation Script") ~= nil then    
                fxFound, articulationMap = reaper.TrackFX_GetNamedConfigParm( track, i, "fx_ident" )
                fxNumber = i
                break
            end
        end
        if fxFound then          
            return effectsPath .. seperator .. articulationMap
        end
    end
end


function getFirstArticulationMapFXJsonLine(returnPath)
    local path = getFirstArticulationMapFX()
    if path then 
        local jsonStr = file_handling.readFileForJsonLine(path)
        if jsonStr then
            if returnPath then 
                return path 
            else
                return jsonStr
            end
        end
    end
    return false 
end



-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------
-------------------------------




local noteNameValues = midi_note_names.createMidiNotesMap()
local allNoteValuesMap = midi_note_names.createAllMidiNotesArray()
local allWhiteNoteValuesMap = midi_note_names.createAllWhiteMidiNotesArray()

function createAllBlackMidiNotesArray()
    local notes = {}
    local noteNames = { '-', 'C#', '-', 'D#', '-', '-', 'F#', '-', 'G#', '-', 'A#', '-' }
    counter = 0
    for i = 0, 11 do
        for _, noteName in ipairs(noteNames) do
            if noteName == '-' then
                table.insert(notes, false)
            else
                table.insert(notes, noteName .. (i - 2))
            end
        end
    end
    local limitedNotes = {}
    for i = 1, 128 do limitedNotes[i - 1] = notes[i] end
    return limitedNotes
end
local allBlackNoteValuesMap = createAllBlackMidiNotesArray()

function getArrayOfSubarray(origArray, arrayName)
    local newArray = {}
    for _, ar in ipairs(origArray) do
        table.insert(newArray, ar[arrayName]) 
    end
    return newArray
end


function getLargestDelay(specificFilePath)
    jsonString = file_handling.readFileForJsonLine(specificFilePath)
    if jsonString then
        luaTable = json.decodeFromJson(jsonString)

    end
end


function importTable(specificFilePath)
    if not specificFilePath then
        retval, filePath = reaper.GetUserFileNameForRead( articulationScriptsPath .. seperator, "Select an jsfx Articulation Script", "")
    else
        retval = true
        filePath = specificFilePath
    end
    if retval then
        file = io.open(filePath)
        if not file then
            -- The path that could not be opened, which is the one thing worth saying
            -- here. It used to name a global called filename that nothing sets, so the
            -- one line meant to explain a missing file threw on its own way out.
            print("Error: Unable to read file " .. tostring(filePath))
            return nil
        end
        local jsonString = file_handling.readFileForJsonLine(filePath)
        
        if jsonString then
            -- we add an undo point.
            undo_redo.commit({tableInfo, mapping})
            if not file_handling.importJsonString(jsonString) then
                -- in case we could not import the json, we remove the undo point.
                undo_redo.undo()
            else
                json_text.clearForKeyswitchInfo(tableInfo)
                -- What is on screen is what is in the file, so there is nothing to lose
                -- yet. Marked here as well as at the end: this path returns straight to
                -- the caller, so leaving the mark to the line below meant only a FAILED
                -- read counted as saved. A map that opened properly came up already
                -- reading as changed, and the next Edit or Open offered to save a file
                -- that had just been read off the disk.
                markMapSaved()
                return true
            end
        end
        -- modifierSettings,mappingType,mapping.CC, mapping.NoteH, mapping.NoteM, tableInfo, #tableInfo, mapName = unpickle(fileText)
    end
    -- What is on screen is what is in the file, so there is nothing to lose yet.
    markMapSaved()
end



function openArticulationFolder() 
    file_handling.openFolderInExplorer(articulationScriptsPath) 
end


-- Reading names off the screen (ocr_capture.lua). Where they go is worked out when the
-- reading is asked for, as it always was: below the selection where more than one row is
-- selected, else from the row in focus. The reading is begun here and asked after until it
-- has its names -- at once on macOS and Linux, whose capture holds REAPER until the region
-- is drawn, and on Windows over the frames the snip is up for: see drawOcrProgress.
function importOCR()
    ocrRow = selectedArticulationsCountKeys and (#selectedArticulationsCountKeys > 1 and selectedArticulationsCountKeys[#selectedArticulationsCountKeys] + 1 or (focusedRow and focusedRow or 1)) or 1
    ocrJob = ocr_capture.start()
    pollOCR()
end

-- The reading in hand, asked after: nothing yet, or its names, put into the table a row
-- each, in the column in focus or else the title.
function pollOCR()
    if not ocrJob then return end
    local lines = ocr_capture.poll(ocrJob)
    if not lines then return end
    ocrJob = nil
    if #lines > 0 then
        local row = ocrRow or 1
        selectedArticulations = {}
        selectedArticulationsCountKeys = {}
        for i, name in ipairs(lines) do
            local useRow = row + i - 1
            local focusedColumnName = focusedColumn and mappingType[focusedColumn] or "Title"
            if focusedColumnName then
                if not tableInfo[useRow] then tableInfo[useRow] = {} end
                tableInfo[useRow][focusedColumnName] = name

                selectedArticulations[useRow] = true
                table.insert(selectedArticulationsCountKeys, useRow)
                focusedRow = useRow
            end
        end
    end
end

-- Called off by escape or the popup's button: before the capture has been asked for, or
-- while Windows' snip is waited for.
function stopOCR()
    run_ocr = false
    if ocrJob then
        ocr_capture.cancel(ocrJob)
        ocrJob = nil
    end
end


function start_importOCR()
    if first_ocr_run < 2 then
        first_ocr_run = first_ocr_run + 1
    else
        run_ocr = false
        importOCR()
    end
end

-- The popup over the window from the press until the names are in, opened every frame it
-- is needed and closed the first frame it is not, as Play all's is. Up for two frames
-- before the capture is asked for, so it has been drawn by then: on macOS and Linux the
-- capture holds REAPER, and this is what is on the screen meanwhile. On Windows the snip
-- is waited for here a frame at a time, and escape or the button calls the waiting off.
-- The snip's own escape closes the snip and says nothing about it, so this, still up
-- after it, is what is left saying what to do.
function drawOcrProgress()
    local name = "Select area on screen to read"
    local reading = run_ocr or ocrJob ~= nil
    if reading then reaper.ImGui_OpenPopup(ctx, name) end
    local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
    reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
    if reaper.ImGui_BeginPopupModal(ctx, name, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
        if not reading then
            reaper.ImGui_CloseCurrentPopup(ctx)
        elseif reaper.ImGui_Button(ctx, "Press escape to stop OCR", 300, 20) or escape then
            stopOCR()
        end
        reaper.ImGui_EndPopup(ctx)
    end
    -- After the popup, so a capture that holds REAPER is asked for with it drawn.
    if run_ocr then
        start_importOCR()
    elseif ocrJob then
        pollOCR()
    end
end

-- FROM CLIPBOARD
function importArticulationSet(onlyJson, openJson)
    function splitString(inputstr, sep)
        sep = sep or "%s"
    
        local t = {}
        local pattern = "%s*([^" .. sep .. "]+)%s*"
    
        for str in inputstr:gmatch(pattern) do
            t[#t+1] = str
        end
    
        return t
    end
    

    clipboard = openJson and openJson or reaper.CF_GetClipboard()
    if clipboard then
        if clipboard:match("//json") ~= nil then 
            local jsonString = clipboard:gsub("//json:", "") 
            -- we add an undo point.
            undo_redo.commit({tableInfo, mapping})
            if not file_handling.importJsonString(jsonString) then
                -- in case we could not import the json, we remove the undo point.
                undo_redo.undo()
            end
        elseif focusedColumn and not onlyJson then
            local row = focusedRow and focusedRow or 0
            for line in string.gmatch(clipboard, "([^\n]*)\n?") do
                if line ~= "" then -- To avoid adding empty strings if the string ends with a newline
                    parts = splitString(line, line:match("\t") ~= nil and "\t" or ";")
                    
                    for i, name in ipairs(parts) do
                        columnToInsertTo = focusedColumn + i - 1
                        focusedColumnName = mappingType[columnToInsertTo]
                        if focusedColumnName then
                            if mapping_handling.getNoteNumber(focusedColumnName) then
                                nameNumber = tonumber(name)
                                if not nameNumber then
                                    nameNumber = tonumber(noteNameValues[name])
                                end
                                name = nameNumber
                            end
                            if not tableInfo[row] then tableInfo[row] = {} end
                            
                            tableInfo[row][focusedColumnName] = name
                            
                        end
                    end
                    -- reaper.ShowConsoleMsg()
                    row = row + 1
                    --if #tableInfo < lineCount then
                        --#tableInfo = inputLine
                    --end
                end
            end
        end
    end
end

-- TO CLIPBOARD (Google Sheets / TSV format)
-- includeHeaders: prepend a header row with column names
-- onlySelected:   export only selected rows; falls back to all rows if nothing is selected
function exportArticulationSetToClipboard(includeHeaders, onlySelected)
    local lines = {}

    if includeHeaders then
        local header = {}
        for _, col in ipairs(mappingType) do
            table.insert(header, tostring(col))
        end
        table.insert(lines, table.concat(header, "\t"))
    end

    local hasSelection = selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0
    local rowIndices
    if onlySelected and hasSelection then
        rowIndices = selectedArticulationsCountKeys
    else
        rowIndices = {}
        for i = 1, #tableInfo do table.insert(rowIndices, i) end
    end

    for _, rowIdx in ipairs(rowIndices) do
        local rowData = tableInfo[rowIdx] or {}
        local cols = {}
        for _, col in ipairs(mappingType) do
            local val = rowData[col]
            table.insert(cols, val ~= nil and tostring(val) or "")
        end
        table.insert(lines, table.concat(cols, "\t"))
    end

    reaper.CF_SetClipboard(table.concat(lines, "\n"))
end

function deleteRowsStart()
    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
    deleteRowsAction = 1
end

function moveRowStart(direction) --if reaper.ImGui_IsAnyItemFocused(ctx) then
    if not moveRowsAction then 
        reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
        moveRowsAction = 1
        moveRowsDirection = direction
    end
end

function deleteRows()
    if selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0 then  
        undo_redo.commit({tableInfo, mapping})
        for i = #selectedArticulationsCountKeys, 1, -1 do
            local rowKey = selectedArticulationsCountKeys[i]
            table.remove(tableInfo, rowKey) 
        end
    end 
end

function makeArticulationALaneOrNot()
    if selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0 then  
        undo_redo.commit({tableInfo, mapping})
        for i = #selectedArticulationsCountKeys, 1, -1 do
            local rowKey = selectedArticulationsCountKeys[i]
            if tableInfo[rowKey].isLane then
                tableInfo[rowKey].isLane = nil
            else
                tableInfo[rowKey].isLane = true
            end
        end
    end 
end

function duplicateRows() 
    if (selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0) then  
        undo_redo.commit({tableInfo, mapping})
        local rowsToDuplicate = {}
        for i, row in ipairs(selectedArticulationsCountKeys) do
            rowsToDuplicate[i] = {}
            for k, v in pairs(tableInfo[row]) do
                rowsToDuplicate[i][k] = v
            end
        end
        
        local newSelectedArticulationsCountKeys = {}
        local newSelectedArticulations = {}
        if #selectedArticulationsCountKeys > 0 then 
            for i = #selectedArticulationsCountKeys, 1, -1 do
                local rowKey = selectedArticulationsCountKeys[i]
                table.insert(tableInfo, rowKey + 1, rowsToDuplicate[selectedArticulations[rowKey]]) 
                newSelectedArticulations[rowKey + i] = i
                newSelectedArticulationsCountKeys[i] = rowKey + i
            end
        end
        selectedArticulations = newSelectedArticulations
        selectedArticulationsCountKeys = newSelectedArticulationsCountKeys
        focusNextRow = true
        setFocusOnNewMapping = true
    end
end


-- Where a new articulation goes.
--
--   nil or "below"  after the last selected row, which is what the button has always done
--   "above"         before the first selected row
--   "end"           after everything, whatever is selected
--
-- Answers nothing when asked to go above or below with nothing selected, so the caller
-- can leave those off the menu rather than guess at a row.
function articulationInsertRow(where)
    local selected = selectedArticulationsCountKeys
    local haveSelection = selected and #selected > 0
    if where == "end" then return #tableInfo + 1, false end
    if not haveSelection then
        if where == "above" or where == "below" then return nil end
        return #tableInfo + 1, false
    end
    if where == "above" then
        local first = selected[1]
        for _, row in ipairs(selected) do
            if row < first then first = row end
        end
        return first, true
    end
    local last = selected[#selected]
    for _, row in ipairs(selected) do
        if row > last then last = row end
    end
    if last > #tableInfo then return #tableInfo + 1, false end
    return last + 1, true
end

function addArticulation(multi, where)
    undo_redo.commit({tableInfo, mapping})
    local insertRow, insertRowFromSelection = articulationInsertRow(where)
    if not insertRow then return end
    
    if not multi then
        table.insert(tableInfo, insertRow, {})
    else
        for i = 1, multi do
            table.insert(tableInfo, insertRow, {}) 
        end
    end
    
    if not insertRowFromSelection then 
        selectNewArt = true  -- fix to not select last only
    else
        focusNextRow = true
    end
    
    --selectedArticulations = {}
    --lastSelectedRow = nil 
    --updateItemFocus(insertRow, focusedColumn, 0, 0)
    addNewArticulation = true
end


-- Whether the map has anything in it that is not in the file it came from.
--
-- A map nobody has touched goes quietly: replacing it or closing the window loses
-- nothing, so there is nothing to ask about. The signature is what the map consists of,
-- with the time it was written left out -- see json_text.signature.
function currentMapSignature()
    return json_text.signature({
        mapName = mapName,
        tableInfo = tableInfo,
        mapping = mapping,
        instrumentSettings = instrumentSettings,
        layerInfo = layerInfo,
        columnNames = columnNames,
        columnOptions = columnOptions,
    })
end

-- Called when the map and the file agree: after it is saved, loaded, or reset.
function markMapSaved()
    savedMapSignature = currentMapSignature()
end

-- =================================================================================
-- Live preview
-- =================================================================================
--
-- This table, in front of the articulation surfaces, following it as it is typed.
--
-- Nothing is generated and nothing is written: no script, no file, nothing put on a track.
-- The map goes across as the same //json: line a script carries at the top of it, and the
-- background server reads it with the two functions it reads a real script's map with -- so
-- the preview is laid out by exactly the rules the generated script would be laid out by.
-- Layers, groups, colours, keyboard triggers, live articulations and the dynamic-layer
-- arrangement all come out of the map itself and are right for free.
--
-- It used to BE the script: generated, written over the file and re-added to every track
-- that held it, so that what REAPER loaded was the real thing. That is a truer likeness
-- and it cost too much -- somebody looking at a map had it rewritten under them, every
-- track holding it was rebuilt and recompiled, and a long map could not keep up with
-- typing.
--
-- What the preview cannot do is be played by a note, because there is no script in the
-- chain to play it. So a click on a surface comes back here instead: see sendLivePreview.
--
-- Two timers, because neither alone is enough:
--
--   CHECK    how often the map is ASKED whether it changed. The question is a signature of
--            the whole map -- every row, every column, every setting, sorted and written
--            out -- which is not a thing to do sixty times a second on a long map.
--
--   SETTLE   how long it then has to sit still before it is handed over. Typing a name is
--            a change per keystroke, and each hand-over has the surfaces rebuild their
--            tables. Short, because handing over is cheap now: it is one ExtState.
local LIVE_PREVIEW_CHECK = 0.1
local LIVE_PREVIEW_SETTLE = 0.15
local livePreviewSeen, livePreviewChangedAt, livePreviewCheckedAt

-- Hands the map to the surfaces. The name goes with it, because a preview has no track and
-- no FX for them to read a name off -- which is also why a map with no name is not handed
-- over at all: there would be nothing to show it as. Asked here rather than in front of
-- every caller, the tickbox being one of them.
function writeLivePreview()
    if type(mapName) ~= "string" or mapName == "" then return end
    live_preview.publish(json_text.get(), mapName)
end

-- Which rows a set of chosen articulations is, one per layer.
--
-- The layers are worked out the way the generator works them out, because they have to be
-- the same layers: the server counts from the map and so does this, and a row the
-- arrangement is not showing arrives empty and is passed over. The way back from an
-- articulation to its row is by identity -- getArticulationsLayersFromTbl hands the rows
-- themselves to the layers -- so nothing has to be matched up by name.
function livePreviewRowsFor(chosen)
    local layers, _, mappingUsed = export.getArticulationsLayersFromTbl(tableInfo, mapping)
    local rowOf = {}
    for row, used in pairs(mappingUsed or {}) do rowOf[used] = row end

    local rows = {}
    for layer, arts in ipairs(layers or {}) do
        local wanted = chosen and chosen[layer]
        if wanted then
            local found, only, count = nil, nil, 0
            for _, art in ipairs(arts) do
                if not art.isLane then
                    count = count + 1
                    only = art
                    if art.indexInLayer == wanted then found = art end
                end
            end
            if found then
                -- An articulation the table no longer holds has no row to play.
                local row = rowOf[found]
                if row then rows[#rows + 1] = { row = row } end
            elseif count == 1 and wanted == 1 then
                -- A layer's places run one past its last articulation, and sitting there is
                -- nothing chosen in it -- which is how a layer of one is switched off. Nothing
                -- goes out from there unless the row holds a value written to follow the
                -- toggle, which is for the sending to say; the row has to be handed over for
                -- it to be asked at all.
                local row = rowOf[only]
                if row then rows[#rows + 1] = { row = row, off = true } end
            end
        end
    end
    return rows
end

-- Plays what a surface was clicked on.
--
-- The same MIDI the generated script would send, out of the same rows: every layer the
-- arrangement is showing, each on whatever articulation it is on, sent in one go. And with
-- any articulation script on the selected track bypassed while it goes, exactly as the
-- table's own play button does -- a script in the chain would otherwise answer these
-- keyswitches as though they were somebody playing.
--
-- No audition note. The table's play button sounds one because the point of it is to hear
-- the articulation; a surface is the instrument's own switch, and the real script does not
-- sound anything either.
-- Where a track's articulation script sits, if it has one.
local function articulationScriptOn(track)
    if not track then return nil end
    if reaper.ValidatePtr2 and not reaper.ValidatePtr2(0, track, "MediaTrack*") then return nil end
    for i = 0, reaper.TrackFX_GetCount(track) - 1 do
        local _, fxName = reaper.TrackFX_GetFXName(track, i)
        if fxName:match("Articulation Script") then return i end
    end
    return nil
end

-- Which tracks the preview has switched a script off on.
--
-- Remembered rather than worked out again when it is time to switch them back on: by then
-- the selection has usually moved on, and asking which tracks are selected would put the
-- wrong ones back -- and leave the right ones switched off for the rest of the session.
local livePreviewBypassed = {}

-- While the preview is up, the Creator's table IS the articulation script: a script on the
-- track would answer the same keyswitches over again as though somebody were playing them.
-- So it is switched off for as long as the preview is up, rather than for the tenth of a
-- second the audition button needs.
--
-- Called every frame the tickbox is on, which is also what makes it follow the selection:
-- a track that is no longer selected is switched back on, and whatever is selected now is
-- switched off.
function holdLivePreviewBypass()
    local wanted = {}
    for i = 0, reaper.CountSelectedTracks(0) - 1 do
        local track = reaper.GetSelectedTrack(0, i)
        if track then wanted[tostring(track)] = track end
    end
    -- Put back first, so moving from one track to another leaves nothing behind.
    for key, track in pairs(livePreviewBypassed) do
        if not wanted[key] then
            local fx = articulationScriptOn(track)
            if fx then reaper.TrackFX_SetEnabled(track, fx, true) end
            livePreviewBypassed[key] = nil
        end
    end
    for key, track in pairs(wanted) do
        if not livePreviewBypassed[key] then
            local fx = articulationScriptOn(track)
            -- Only a track that has one is remembered, so a track with no script is looked
            -- at again next frame rather than counted as switched off.
            if fx then
                reaper.TrackFX_SetEnabled(track, fx, false)
                livePreviewBypassed[key] = track
            end
        end
    end
end

-- The preview has gone: the tickbox went off, the window closed, or the map was handed
-- back. Everything the preview switched off goes back on.
function releaseLivePreviewBypass()
    for key, track in pairs(livePreviewBypassed) do
        local fx = articulationScriptOn(track)
        if fx then reaper.TrackFX_SetEnabled(track, fx, true) end
        livePreviewBypassed[key] = nil
    end
end

function sendLivePreview(chosen)
    -- The table has not been drawn yet, which is where this lives. One frame, at most.
    if type(findChannelOffset) ~= "function" then return end
    local rows = livePreviewRowsFor(chosen)
    if #rows == 0 then return end

    local held = {}
    for _, chosenRow in ipairs(rows) do
        local row, off = chosenRow.row, chosenRow.off
        local channelOffset = findChannelOffset(row)
        for column = 1, columnAmount do
            local columnName = mappingType[column]
            if mapping_handling.getNoteNumber(columnName) then
                -- Asked of the value rather than of the cell: an emptied cell holds "",
                -- which is true in Lua and is not a byte.
                local msg2 = tonumber(tableInfo[row][columnName])
                -- A velocity written as a T follows the toggle, and is the only thing a
                -- toggle sends once it is off: a fixed number belongs to the on side alone.
                local raw = tableInfo[row][columnName .. "Velocity"]
                local follows = mapping_handling.isToggleValue(raw)
                if msg2 and (follows or not off) then
                    local msg3
                    if follows then
                        msg3 = mapping_handling.toggleValue(raw, "note", not off)
                    else
                        msg3 = tonumber(raw) or 127
                    end
                    reaper.StuffMIDIMessage(0, 0x90 + channelOffset, msg2, msg3)
                    -- A keyswitch is a switch and not a note being held, unless the map
                    -- says it is held -- in which case it is left down, as the script
                    -- leaves it down.
                    if not tableInfo[row][columnName .. "Held"] then
                        held[#held + 1] = { channelOffset, msg2, msg3 }
                    end
                end
            elseif mapping_handling.getCCNumber(columnName) then
                local msg2 = mapping_handling.getCCNumber(columnName)
                local raw = tableInfo[row][columnName]
                local follows = mapping_handling.isToggleValue(raw)
                local msg3
                if follows then
                    msg3 = mapping_handling.toggleValue(raw, "cc", not off)
                else
                    msg3 = tonumber(raw)
                end
                if msg2 and msg3 and (follows or not off) then
                    reaper.StuffMIDIMessage(0, 0xB0 + channelOffset, msg2, msg3)
                end
            end
        end
    end
    for _, off in ipairs(held) do
        reaper.StuffMIDIMessage(0, 0x80 + off[1], off[2], off[3])
    end
    -- Nothing is put back here. The script on the track is off for as long as the preview
    -- is up -- see holdLivePreviewBypass -- rather than for the tenth of a second the
    -- audition button borrows it for, which is what this used to ask for: a click on a
    -- surface switched the script back on a moment later, and the next note played
    -- through it as well as through the preview.
end

-- Called once a frame. Does nothing at all while the tickbox is off, which is the usual
-- case and is why the signature is not worked out until it is on.
function runLivePreview()
    if not (appSettings and appSettings.livePreview) then
        if livePreviewSeen ~= nil then live_preview.withdraw() end
        livePreviewSeen, livePreviewChangedAt, livePreviewCheckedAt = nil, nil, nil
        releaseLivePreviewBypass()
        return
    end
    -- Every frame, so it follows the selection: the track the preview is standing in for
    -- has its own script switched off, and a track it has left has it switched back on.
    holdLivePreviewBypass()
    local now = reaper.time_precise()
    if not livePreviewCheckedAt or now - livePreviewCheckedAt >= LIVE_PREVIEW_CHECK then
        livePreviewCheckedAt = now
        local signature = currentMapSignature()
        if livePreviewSeen == nil then
            -- The first look after the tickbox went on. The map goes over as it stands:
            -- turning the tickbox on is itself the asking.
            livePreviewSeen = signature
            livePreviewChangedAt = now
        elseif signature ~= livePreviewSeen then
            livePreviewSeen = signature
            livePreviewChangedAt = now
        end
    end

    if livePreviewChangedAt and now - livePreviewChangedAt >= LIVE_PREVIEW_SETTLE then
        livePreviewChangedAt = nil
        writeLivePreview()
    end

    -- And whatever a surface has been clicked on since the last frame. Read every frame:
    -- it is one ExtState and a click is meant to sound when it is clicked.
    local asked = live_preview.asked()
    if asked then sendLivePreview(asked.chosen) end
end

-- Whether there is a map here at all.
--
-- An articulation name is the one thing a map cannot do without. Columns, instrument
-- settings, even a name of its own are the setting-up of something that is not there
-- yet -- and the Creator hands itself a named, empty map more or less constantly: "Create
-- new script" makes one named after the track, and adding a column to it is a change to
-- nothing.
--
-- So a table with no articulation name in it is a script nobody has started, and closing
-- the window or opening another map over it loses nothing worth asking about.
function mapIsStarted()
    for row = 1, #(tableInfo or {}) do
        if rowIsAnArticulation(row) then return true end
    end
    return false
end

function mapHasUnsavedChanges()
    -- Nothing has been marked yet, which is the very first frame: whatever is here came
    -- from the file or from nothing, so it counts as saved.
    if savedMapSignature == nil then
        markMapSaved()
        return false
    end
    -- Nothing in it is an articulation yet, so there is no map to lose: see mapIsStarted.
    if not mapIsStarted() then return false end
    return currentMapSignature() ~= savedMapSignature
end

-- Asks before throwing the map away, and only when there is something to throw away.
--
-- title and description are what the question looks like; func is what to do once it is
-- answered. The popup offers to save first, which is the answer most people want and
-- the one that was missing.
-- What the button that goes ahead without saving should say.
--
-- Taken from the label of the one beside it rather than given again at every call site:
-- "Save and open" means the other button opens, so it says "Open". Three buttons reading
-- "OK", "Save and open" and "Cancel" left the first one saying the least about what it
-- would do, which is the one that loses the work.
function actionLabelFrom(saveLabel)
    local verb = type(saveLabel) == "string" and saveLabel:match("^Save and (.+)$")
    if not verb or verb == "" then return "OK" end
    return verb:sub(1, 1):upper() .. verb:sub(2)
end

function confirmLosingChanges(title, description, func, funcVal, saveLabel)
    if not mapHasUnsavedChanges() then
        func(funcVal)
        return
    end
    popupOkCancelTitle = title
    popupOkCancelDescription = description
    popupOkCancelFunc = func
    popupOkCancelFuncVal = funcVal
    popupOkCancelSaveLabel = saveLabel
    reaper.ImGui_OpenPopup(ctx, popupOkCancelTitle)
end

-- Opens the Scripts Browser and asks it for a script to open here.
--
-- The browser is the place that knows what maps there are -- it searches them, shows
-- what is in them and reaches the shared library as well as the disk -- so Open goes
-- there rather than to a file dialog that only knows file names.
--
-- The handover is the one the browser's own Edit button already uses: it puts the
-- script's json in articulationMap/openJson and the Creator picks it up. Nothing new
-- is invented here.
function openScriptBrowserForOpening()
    local browserPath = scriptPath .. "Saxmand_Articulation_Scripts Browser.lua"
    local command_id = reaper.AddRemoveReaScript(true, 0, browserPath, false)
    if not command_id or command_id == 0 then
        -- The browser could not be registered, so there is nothing to open. Rather than
        -- do nothing at all, fall back to the file dialog this replaced.
        importTable()
        return
    end
    local isOpen = reaper.GetToggleCommandState(command_id) > 0
    -- so the browser closes itself again afterwards if it was not already up
    reaper.SetExtState("articulationMapConverter", "browserWasOpen", isOpen and "1" or "0", false)
    reaper.SetExtState("articulationMapConverter", "browserMode", "creatorOpen", false)
    if isOpen then
        reaper.SetExtState("articulationMapConverter", "browserShouldFocus", "1", false)
    else
        reaper.Main_OnCommand(command_id, 0)
    end
end

function addLane()
    undo_redo.commit({tableInfo, mapping})
    local insertRow = (selectedArticulationsCountKeys and #selectedArticulationsCountKeys > 0) and selectedArticulationsCountKeys[#selectedArticulationsCountKeys] + 1 or #tableInfo + 1
    table.insert(tableInfo, insertRow, {["isLane"] = true}) 
    selectSpecificArt = insertRow
    selectNewArt = true -- fix to not select last only
    addNewArticulation = true
end



function moveRows(up)
    local firstRow = firstSelectedArticulation
    local lastRow = firstSelectedArticulation
    local direction
    if firstRow then
        -- Extract keys
        local keys = {}
        for k in pairs(selectedArticulations) do table.insert(keys, k) end
        -- Sort keys
        table.sort(keys)
    
        if up then
            direction = -1
        else
            direction = 1
        end
        
        if (up and firstRow > 1) or (not up and lastRow < #tableInfo) then
            if not up then
                local reversedTable = {}
                for i = #keys, 1, -1 do
                    table.insert(reversedTable, keys[i])
                end
                keys = reversedTable
            end
            selectedArticulations = {}
            for i, rowKey in ipairs(keys) do
                rowKeyToMove = tonumber(rowKey)
                --for _, map in pairs(mappingType) do
                    --if tableInfo[map][rowKeyToMove] then
                        local tempMappingInfo = tableInfo[rowKeyToMove + direction]
                        tableInfo[rowKeyToMove + direction] = tableInfo[rowKeyToMove]
                        tableInfo[rowKeyToMove] = tempMappingInfo
                    --end
                --end
                selectedArticulations[rowKeyToMove + direction] = i
            end
    
            setFocus = (firstRow + direction - 1) * columnAmount + focusedColumn - 1
            if setFocus < 1 then
                setFocus = 1
                adjust = -1
            end
            moveRow = true
        end
    end

end
-----------------------------------------------------------------
-- RUN
-- ---
contextName = "Articulation_Scripts"
focusedWindow = reaper.JS_Window_GetFocus()
ctx = reaper.ImGui_CreateContext(contextName)
-- The icons are hung on the context, or ReaImGui lets go of them on a frame that draws
-- none and the next one that wants them makes them again. See articulation_icons.
articulation_icons.useContext(ctx)
-- font = reaper.ImGui_CreateFont('Arial', 30, reaper.ImGui_FontFlags_Bold())
font = reaper.ImGui_CreateFont('Arial', 16)
reaper.ImGui_Attach(ctx, font)
font30 = reaper.ImGui_CreateFont('Arial', 30)
reaper.ImGui_Attach(ctx, font30)
reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigVar_KeyRepeatDelay(), 0.5)
reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigFlags_NavEnableKeyboard(), 0)
--reaper.ImGui_SetConfigVar(ctx, reaper.ImGui_ConfigVar_KeyRepeatRate(), 0.2)

--reaper.ImGui_SetConfigVar(ctx,reaper.ImGui_ConfigVar_MacOSXBehaviors(),0)


function resetCreator()
    --#tableInfo = 0
    mapName = nil
    mapping = {}
    selectedArticulations = {}  
    modifierSettings = default_settings.column_modifiers
    mappingType = {}
    tableInfo = {}
    instrumentSettings = default_settings.getSettings("InstrumentSettings") 
    mapName = nil
    -- Everything a map can hold that is not reset above. Left behind, a new map would
    -- come up carrying the last one's column names and colours.
    layerInfo = {}
    columnNames = {}
    columnOptions = {}
    -- A map with nothing in it has nothing to lose.
    markMapSaved()
end
resetCreator()

waitTimeBeforeRetrigger = 0.2
--[[
tableInfo["Title"] = {}
tableInfo["Group"] = {}
tableInfo["Velocity"] = {}
tableInfo["VelocityType"] = {}
tableInfo["Channel"] = {}
tableInfo["Delay"] = {}
tableInfo["Layer"] = {}
tableInfo["Legato"] = {}
tableInfo["Transpose"] = {}
tableInfo["KT"] = {}
]]
loading = true

-- APP SETTINGS
showToolTip = true
autoFitWindow = true



colorTransparent = reaper.ImGui_ColorConvertDouble4ToU32(0,0,0,0)
colorBlack = reaper.ImGui_ColorConvertDouble4ToU32(0.0,0,0,1)
colorDarkGrey = reaper.ImGui_ColorConvertDouble4ToU32(0.2,0.2,0.2,1)
colorGrey = theme.text_dim -- reaper.ImGui_ColorConvertDouble4ToU32(0.4,0.4,0.4,1)
colorLightGrey = reaper.ImGui_ColorConvertDouble4ToU32(0.6,0.6,0.6,1)
-- The bar behind the row the mouse is in. Lighter than colorDarkGrey, which at 0.2 is too
-- near the row behind it to read as anything.
colorRowHighlight = reaper.ImGui_ColorConvertDouble4ToU32(0.34,0.34,0.34,1)
colorWhite = reaper.ImGui_ColorConvertDouble4ToU32(1, 1, 1,1)
colorBlue = reaper.ImGui_ColorConvertDouble4ToU32(0.2, 0.2, 1,1)
colorRed = reaper.ImGui_ColorConvertDouble4ToU32(1, 0.2, 0.2,1)
-- A cell that is allowed but probably not meant: red is for one that is wrong.
colorOrange = reaper.ImGui_ColorConvertDouble4ToU32(1, 0.6, 0.1, 1)
colorAlmostWhite = reaper.ImGui_ColorConvertDouble4ToU32(0.8, 0.8, 0.8,1)

-- The box of a tickbox in a popup.
--
-- ImGui draws it in FrameBg, which the theme sets a shade off the popup's own background:
-- on a menu that reads as no box at all, only a tick that comes and goes with nothing
-- around it. These put a background behind it. See popupCheckbox.
colorPopupCheckbox = reaper.ImGui_ColorConvertDouble4ToU32(0.34, 0.34, 0.37, 1)
colorPopupCheckboxHovered = reaper.ImGui_ColorConvertDouble4ToU32(0.44, 0.44, 0.48, 1)
colorPopupCheckboxActive = reaper.ImGui_ColorConvertDouble4ToU32(0.52, 0.52, 0.56, 1)

colorTabSelected = reaper.ImGui_ColorConvertDouble4ToU32(0.3,0.1,0.4,1)
colorTabHovered = reaper.ImGui_ColorConvertDouble4ToU32(0.4,0.2,0.6,1)
colorTab = reaper.ImGui_ColorConvertDouble4ToU32(0.3,0.1,0.4,0.6)
--[[
mapping.CC[4] = {}
modifierSettings.CC4 = "Same"
modifierSettings.CC4Increment = 1
tableInfo["CC4"] = {}
kts = {"1","2","q","w"}
for i = 1, 4 do 
  tableInfo["CC4"][i] = 20 + i*20
  tableInfo["Title"][i] = "Hej " .. i 
  tableInfo["Group"][i] = "Short"
  tableInfo["KT"][i] = kts[i]
end
]]

-- local number = 7
-- aasqrt_value = math.sqrt(number)
function redCross(id, size)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xFF0000FF)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x880000FF)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),math.ceil(size/20 * 6))
    local buttonValue = reaper.ImGui_Button(ctx, "##" .. id, size, size) 
    
    local posX, posY = reaper.ImGui_GetItemRectMin(ctx)
    local sizeW, sizeH = reaper.ImGui_GetItemRectSize(ctx)
    local marg = math.ceil(size/20 * 5)
    local x1 = posX + marg
    local x2 = posX + sizeW - marg
    local y1 = posY + marg
    local y2 = posY + sizeH - marg
    
    local lineThickness = math.ceil(size/20)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x2, y2, 0xFF0000FF, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y2, x2, y1, 0xFF0000FF, lineThickness)
    
    
    reaper.ImGui_PopStyleColor(ctx, 3)
    reaper.ImGui_PopStyleVar(ctx)
    return buttonValue
end

function expandIcon(id, size, enabled)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), enabled and 0x444444FF or colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0x666666FF)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x444444FF)
    reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),math.ceil(size/20 * 6))
    
    local buttonValue = reaper.ImGui_Button(ctx, "##" .. id, size, size) 
    local posX, posY = reaper.ImGui_GetItemRectMin(ctx)
    local sizeW, sizeH = reaper.ImGui_GetItemRectSize(ctx)
    
    local marg = math.ceil(size/20 * 3)
    local x1 = posX + marg
    local x2 = posX + sizeW -marg
    local x3 = x1 + marg
    local x4 = x2 - marg
    local y1 = posY + sizeH / 2
    local y2 = posY + sizeH / 2 - marg
    local y3 = posY + sizeH / 2 + marg
    local lineThickness = math.ceil(size/20)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x2, y1, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x3, y2, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x1 , y1, x3, y3, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x2 , y1, x4, y2, colorLightGrey, lineThickness)
    reaper.ImGui_DrawList_AddLine(draw_list, x2 , y1, x4, y3, colorLightGrey, lineThickness)
    
    
    reaper.ImGui_PopStyleColor(ctx, 3)
    reaper.ImGui_PopStyleVar(ctx)
    return buttonValue
end

function setToolTipFunc(text, color)
    if showToolTip and text then  
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),color and color or colorWhite) 
        reaper.ImGui_SetItemTooltip(ctx, text) 
        reaper.ImGui_PopStyleColor(ctx)
    end
end

----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
----------------------------------------------------------------------
function multipleSelectionOptionsInfo(title, modifierNames, modifierKeys, modifierInfo, compact)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title .. ":")
    --if not modifierSettings[title] then
    --    modifierSettings[title] = modifierNames[1]
    --end
    for i, name in ipairs(modifierNames) do
        --isSelected = modifierSettings[title] == name
        --if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        --end
        -- An id of its own, not the label's.
        --
        -- ImGui takes a button's id from its label, so two buttons labelled the same are
        -- one button as far as it is concerned -- and it says so, naming an id that also
        -- exists elsewhere, which is why the complaint mentioned the Mappings tab. The
        -- keyboard's options are one button per key, and a layout with the same character
        -- on two keys is a layout anyone can make by editing it. The suffix after ## is
        -- part of the id and not of what is drawn.
        local btnName = modifierKeys and modifierKeys[i] .. " = " .. name or name
        if reaper.ImGui_Button(ctx, btnName .. "##option" .. title .. i) then
            modifierSettings[title] = name
            changeValue = true
        end
        if modifierInfo then 
            setToolTipFunc(modifierInfo[i])
        end

        --if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        --end
        
        if changeValue then
            --reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
            for rowKey, counter in pairs(selectedArticulations) do
                tableInfo[rowKey][mappingType[focusedColumn]] = name
            end 
            changeValue = false 
        end 
        
        if i < #modifierNames and i ~= 24 then 
            if compact then
                reaper.ImGui_SameLine(ctx) 
                local posX = reaper.ImGui_GetCursorPosX(ctx) - 8--16
                reaper.ImGui_SameLine(ctx, posX) 
            else
                reaper.ImGui_SameLine(ctx) 
            end
        end
    end
end

function uniqueNumberOption(title, compact)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title .. ":")
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Use any number")

    --[[ 
    local max = 40
    for i = 1, max do
        --isSelected = modifierSettings[title] == name
        --if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        --end
        local btnName = i
        if reaper.ImGui_Button(ctx, btnName) then
            changeValue = true
        end

        --if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        --end
        
        if changeValue then
            setUniqueNumberTrigger(columnName, i)      
        end 
        
        local w = reaper.ImGui_CalcTextSize(ctx, tostring(i), 0, 0)
        reaper.ImGui_SameLine(ctx) 
        local posX = reaper.ImGui_GetCursorPosX(ctx) - 4
        if posX + w + 20 > windowW then 
            reaper.ImGui_NewLine(ctx)
        else
            reaper.ImGui_SameLine(ctx, posX)         
        end
    end ]]
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorTransparent)
    reaper.ImGui_SameLine(ctx)     
    reaper.ImGui_Button(ctx,"dummy1")
    reaper.ImGui_Button(ctx,"dummy2")
    reaper.ImGui_PopStyleColor(ctx, 4)
end

-- The AA column's options: the four numbers, and what each of them is for.
--
-- This column had nothing to show here, and nothing to show meant the rows under the
-- table lost their height the moment the column was focused -- which moved the table
-- itself. So it shows what it has: the four numbers, which is the whole of what the
-- column can hold.
--
-- Greyed where a number is already on an articulation. There is one of each, so a number
-- in use is one that would be taken off whoever holds it, and seeing which are spoken for
-- is most of what there is to know. Clicking it gives it to the rows that are selected
-- all the same -- taking a number off one articulation and putting it on another is how a
-- number is meant to be moved, not something to be stopped from doing.
function autoArticulationOption(columnName, title)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title .. ":")
    for kind = 1, auto_articulation.KINDS do
        local holders = auto_articulation.heldBy(tableInfo, kind, nil, rowIsAnArticulation)
        local used = #holders > 0
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
        if used then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end
        -- An id of its own, not the label's: two of the labels could be edited to read
        -- alike, and two buttons with one id are one button as far as ImGui is concerned.
        if reaper.ImGui_Button(ctx, kind .. " " .. auto_articulation.LABELS[kind]
                .. "##optionAutoArt" .. kind) then
            setAutoArticulationNumber(columnName, kind)
        end
        if used then reaper.ImGui_PopStyleColor(ctx, 1) end
        reaper.ImGui_PopStyleColor(ctx, 1)
        if used then
            local names = {}
            for _, row in ipairs(holders) do
                names[#names + 1] = tostring(tableInfo[row] and tableInfo[row].Title or row)
            end
            setToolTipFunc("Already on " .. table.concat(names, ", ") .. ".\n\n" ..
                "Click to give it to the selected articulations instead:\n" ..
                "there is one of each, so it comes off whoever holds it.")
        else
            setToolTipFunc("Nothing is the " .. auto_articulation.LABELS[kind]:lower() ..
                " of this map yet.\n\n" ..
                "Click to give it to the selected articulations.")
        end
        if kind < auto_articulation.KINDS then reaper.ImGui_SameLine(ctx) end
    end
    -- Padded to the height the other columns' options take, the same way the Stream Deck
    -- index pads itself. The whole point of drawing anything here is that the rows keep
    -- their height, and four buttons on one line are shorter than the two lines the rest
    -- of them come to.
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorTransparent)
    reaper.ImGui_Button(ctx, "dummyAutoArt")
    reaper.ImGui_PopStyleColor(ctx, 4)
end

function multipleSelectionOptionsDropDown(title, array)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title .. ":")
    --if not modifierSettings[title] then
    --    modifierSettings[title] = modifierNames[1]
    --end
    
    local comboText = "\0"
    local selected = 0
    for i, ar in ipairs(array) do
        comboText = comboText .. ar.name.. "\0"
        if tableInfo[focusedRow] and tableInfo[focusedRow][mappingType[focusedColumn]] == ar.name then
            selected = i
        end
    end
    while not tableInfo[focusedRow] do
        focusedRow = focusedRow - 1
    end
    
    reaper.ImGui_SetNextItemWidth(ctx, 200)
    if tableInfo[focusedRow] then 
        if reaper.ImGui_BeginCombo(ctx, "Articulations", tableInfo[focusedRow][mappingType[focusedColumn]]) then --, reaper.ImGui_ComboFlags_WidthFitPreview()) then 
        --ret, val = reaper.ImGui_Combo(ctx, "Articulations", selected, comboText, reaper.ImGui_ComboFlags_WidthFitPreview())
            
            for i, ar in ipairs(array) do
                local isSelected = ar.name == tableInfo[focusedRow][mappingType[focusedColumn]]
                local ret = reaper.ImGui_Selectable(ctx, ar.name, isSelected)
                if ret then
                    tableInfo[focusedRow][mappingType[focusedColumn]] = ar.name
                    for row, val in pairs(tableInfo) do
                        if row ~= focusedRow and tableInfo[row][mappingType[focusedColumn]] == ar.name then
                            tableInfo[row][mappingType[focusedColumn]] = nil
                        end
                    end
                end
            end
            reaper.ImGui_EndCombo(ctx)
        end
    end
end



-- "Even Divided" is a way to be, like Same and Increment: chosen, it stays chosen.
--
-- What it does NOT do any more is divide the column every frame. It used to, from values
-- left over in globals, so the column went on re-dividing itself while another one was
-- being edited. The division happens when a value is typed into the column -- see
-- evenDivided -- and when the option is chosen again with it already chosen, which is how
-- the values are inserted without anything being typed.
dividingModifiers = { ["Even Divided"] = true }

-- Where an even division runs from and to.
--
-- Read off the column itself, at the two ends of the selection: a value above 0 in the
-- first of the selected rows is where the division starts, and one below 127 in the last
-- is where it stops. Typing into either end is therefore how the range is set, and a
-- division already in place reads back the range it was made with -- so dividing again
-- lands on the values that are already there rather than flattening them to 0-127.
function evenDividedRange(columnName)
    local keys = selectedArticulationsCountKeys or {}
    local first, last = keys[1], keys[#keys]
    local from = tonumber(first and tableInfo[first] and tableInfo[first][columnName]) or 0
    local to = tonumber(last and tableInfo[last] and tableInfo[last][columnName]) or 127
    if from < 0 then from = 0 elseif from > 127 then from = 127 end
    if to < 0 then to = 0 elseif to > 127 then to = 127 end
    return from, to
end

-- Spreads values evenly across the selected articulations, between the two given. The
-- ends default to the whole of 0 to 127, which is what a column nothing has been typed
-- into is divided across.
function spreadEvenlyAcrossSelection(columnName, from, to)
    local keys = selectedArticulationsCountKeys or {}
    if #keys < 2 then return false end
    from = tonumber(from) or 0
    to = tonumber(to) or 127
    undo_redo.commit({tableInfo, mapping})
    -- By the order they are in rather than by the counter each row carries: a row
    -- toggled out of the selection is left in the table as false, and false - 1 is not
    -- a number.
    for counter, rowKey in ipairs(keys) do
        local newNumber = math.floor(from + ((to - from) / (#keys - 1)) * (counter - 1) + 0.5)
        if newNumber > 127 then newNumber = 127 end
        if newNumber < 0 then newNumber = 0 end
        setNewTableValue(rowKey, columnName, newNumber)
    end
    undo_redo.commit({tableInfo, mapping})
    return true
end

-- Inserting the values because the option was chosen again, rather than because a value
-- was typed. Answers nothing: it is one of the two ways the division is asked for.
function insertEvenDivision(columnName)
    spreadEvenlyAcrossSelection(columnName, evenDividedRange(columnName))
end

function multipleSelectionOptions(title, modifierNames)
    --reaper.ImGui_SetCursorPosX(ctx, 200)
    if title:match("Note") ~= nil then
        shownTitle = "Note"
    elseif title:match("CC") ~= nil then
        shownTitle = "Controller"
    else
        shownTitle = title
    end
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Fill in options for " .. shownTitle .. ":")
    if not modifierSettings[title] then
        -- Where the table already drew it from: see startingModifier.
        modifierSettings[title] = features.startingModifier(title) or modifierNames[1]
    end
    for i, name in ipairs(modifierNames) do
        isSelected = modifierSettings[title] == name
        if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        end
        if not modifierSettings[title .. "Increment"] then
            modifierSettings[title .. "Increment"] = 1
        end
        -- The option's place in the list is its key command: options.1 is the first option
        -- of whichever column is focused. On release, as it always was.
        if not iconPickerIsUp and key_commands.released("options." .. i) then
            -- Asking for it again, with it already chosen, is what inserts the values.
            if isSelected and dividingModifiers[name] then
                insertEvenDivision(title)
            end
            modifierSettings[title] = name
            if isSelected and name == "Increment" then
                popup = name
                modifierSettingsPopupName = title .. name
                modifierSettingsPopupMin = 1
                modifierSettingsPopupMax = 127
            end
        end
        if name == "Increment" then
            isPositive = modifierSettings[title .. name] >= 0
            extendedName = isPositive and "+" or ""
            if reaper.ImGui_Button(ctx, name .. ": " .. extendedName .. modifierSettings[title .. name]) then
                if isSelected then
                    popup = name
                    modifierSettingsPopupName = title .. name
                    modifierSettingsPopupMin = 1
                    modifierSettingsPopupMax = 127
                else
                    modifierSettings[title] = name
                end
            end
        else
            if reaper.ImGui_Button(ctx, name) then
                -- Pressing it again, with it already chosen, is what inserts the values.
                if isSelected and dividingModifiers[name] then
                    insertEvenDivision(title)
                end
                modifierSettings[title] = name
            end
            if dividingModifiers[name] then
                setToolTipFunc(#(selectedArticulationsCountKeys or {}) >= 2
                    and "Spreads values evenly across the selected articulations.\n\n" ..
                        "The ends are the values at the ends of the selection: type one\n" ..
                        "above 0 into the first, or one below 127 into the last, and the\n" ..
                        "rest are divided between them. Press this again to insert them\n" ..
                        "without typing anything."
                    or "Select two or more articulations to spread values across them.")
            end
        end

        if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        end

        local shortcut = key_commands.shortcutText("options." .. i)
        if shortcut then
            reaper.ImGui_SameLine(ctx)
            reaper.ImGui_TextColored(ctx, 0x777777FF, shortcut)
        end


        if i ~= 3 and i < #modifierNames then reaper.ImGui_SameLine(ctx) end
    end
end

function multipleSelectionVelocity(title, modifierNames, defaultType)
    reaper.ImGui_TextColored(ctx, 0x777777FF, "Options for " .. title)

    if not firstSelectedArticulation then
        firstSelectedArticulation = focusedRow
    end
    
    if not tableInfo[firstSelectedArticulation][title .. "Type"] then
        tableInfo[firstSelectedArticulation][title .. "Type"] = defaultType and defaultType or modifierNames[1]
    end
    for i, name in ipairs(modifierNames) do
    
        isSelected = tableInfo[firstSelectedArticulation][title .. "Type"] == name
        if not isSelected then
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            -- reaper.ImGui_PushStyleColor(ctx,reaper.ImGui_Col_Text(),0xFF0000FF)
        end

        -- Asking for it again, with it already chosen, is what inserts the values. The
        -- option is kept on the rows rather than in modifierSettings here, but it is the
        -- same option and it behaves the same way.
        local chooseIt = false
        if not iconPickerIsUp and key_commands.released("options." .. i) then
            chooseIt = true
        end

        if reaper.ImGui_Button(ctx, name) then
            chooseIt = true
        end
        if dividingModifiers[name] then
            setToolTipFunc(#(selectedArticulationsCountKeys or {}) >= 2
                and "Spreads velocities evenly across the selected articulations.\n\n" ..
                    "The ends are the values at the ends of the selection: type one\n" ..
                    "above 0 into the first, or one below 127 into the last, and the\n" ..
                    "rest are divided between them. Press this again to insert them\n" ..
                    "without typing anything."
                or "Select two or more articulations to spread velocities across them.")
        end

        if chooseIt then
            if isSelected and dividingModifiers[name] then
                insertEvenDivision(title)
            end
            for rowKey, counter in pairs(selectedArticulations) do
                tableInfo[rowKey][title .. "Type"] = name
            end
        end

        if not isSelected then
            reaper.ImGui_PopStyleColor(ctx, 1)
        end

        local shortcut = key_commands.shortcutText("options." .. i)
        if shortcut then
            reaper.ImGui_SameLine(ctx)
            reaper.ImGui_TextColored(ctx, 0x777777FF, shortcut)
        end


        if i % 3 ~= 0 and i < #modifierNames then reaper.ImGui_SameLine(ctx) end
    end
end

-------------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------------
-------------------------------------------------------------------------------------------

-- How much room the row of buttons along the bottom of the window needs.
--
-- It used to be two rows and the figure was written out at each of the five places that
-- leave space for it. It is one row now, so the row sits at the bottom and the tables have
-- the rest -- and everything that reserves space asks here, or they drift apart again.
--
-- Measured from the frame height rather than the font size, so it follows the style.
-- The room kept beside the Layer field, for the colour box drawn there.
--
-- The box is 16 wide with a little air after it, and the cell pads both sides of whatever
-- is in it, so the field has to stop short of all of that: a field given the whole column
-- puts the box past the column's right edge.
-- Whether this map carries layer colours at all.
--
-- Asked of the registry rather than of the mapping table, because a map written before
-- the column existed says nothing and has them: see features.columnOn.
function layerColorsOn()
    return features.columnOn(mapping, "LayerColor")
end

function layerSwatchSpace()
    if not layerColorsOn() then return 0 end
    local cellPadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
    return 20 + math.ceil((cellPadX or 4) * 2)
end

-- The room kept beside the Title field for the articulation's colour box.
--
-- Exactly what the box claims, and no more. It used to borrow layerSwatchSpace, which
-- gives up the cell's padding on top of the box: the field then stopped short of the
-- column by that padding and it showed as a gap between the box and the next column.
function articulationColorSpace()
    return 20
end

function bottomRowSpace()
    return math.ceil(reaper.ImGui_GetFrameHeight(ctx)) + 10
end

-- What the columns that size themselves to their contents are holding right now.
--
-- The Layer column shows a layer's name rather than its number, so it has to be wide
-- enough for the longest name in the map; UI Text is free text and does the same. Every
-- other column keeps the fixed width it has always had, and so do these two whenever
-- nothing in them is longer than that.
function longestColumnValues()
    local layerNames = {}
    for _, info in pairs(layerInfo or {}) do
        if type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
            layerNames[#layerNames + 1] = info.name
        end
    end
    local uiTexts = {}
    for row = 1, #(tableInfo or {}) do
        local text = tableInfo[row] and tableInfo[row].UIText
        if type(text) == "string" and text ~= "" then
            uiTexts[#uiTexts + 1] = text
        end
    end
    return { Layer = layerNames, UIText = uiTexts }
end

-- Whether a row is an articulation rather than a lane or an empty line.
--
-- Only these get an icon, or a guessed Auto articulation number: a lane borrows the row
-- above it and an untitled row is not an articulation at all, so guessing for either
-- would put an icon where there is nothing to put it on.
--
-- Up here rather than in the row loop with the rest of the table's drawing, because
-- adding a column happens before that loop has ever run: the button that adds Auto
-- articulation fills the column in as it is added, and down there this would still be
-- nothing on that first frame.
-- One character off the end of a string, not one byte.
--
-- The search boxes take whatever the keyboard sends, and a letter outside ASCII is
-- several bytes: taking a byte off the end of "sordinø" leaves half a character behind,
-- which draws as a broken glyph and never matches anything again.
function dropLastCharacter(text)
    if type(text) ~= "string" or text == "" then return "" end
    local ok, at = pcall(utf8.offset, text, -1)
    if ok and at then return text:sub(1, at - 1) end
    -- Not valid UTF-8 to begin with, so there is no character to speak of: a byte it is.
    return text:sub(1, -2)
end

function rowIsAnArticulation(row)
    local info = tableInfo[row]
    return type(info) == "table" and not info.isLane
        and info.Title ~= nil and tostring(info.Title):match("%S") ~= nil
end

-- Guessing the Auto articulation column in: the first spiccato, the first staccato, the
-- first portato or tenuto and the first legato or sustain the map holds, one each, by the
-- icons and then by the names.
--
-- Up here for the same reason rowIsAnArticulation is: the button that adds the column
-- fills it in as it is added, which happens before the table has ever been drawn.
--
-- Bracketed in commits the way the Icon column's Auto fill is, so putting it back takes
-- the same undo it takes there.
function fillAutoArticulation()
    local filled = auto_articulation.fill(tableInfo, rowIsAnArticulation,
        auto_articulation.storedNames())
    if next(filled) == nil then return false end
    undo_redo.commit({tableInfo, mapping})
    for row, number in pairs(filled) do
        if type(tableInfo[row]) == "table" then
            tableInfo[row][auto_articulation.FIELD] = number
        end
    end
    undo_redo.commit({tableInfo, mapping})
    return true
end

-- The three places an articulation can be added, and whether each is open.
--
-- Above and below are about a selection, so with nothing selected they are offered but
-- cannot be chosen: taking them off the menu would move the one that is left straight
-- under the cursor that was going for it.
function articulationInsertPlaces()
    local places = {}
    for _, item in ipairs({
        { where = "above", label = "Insert above selection" },
        { where = "below", label = "Insert below selection" },
        { where = "end",   label = "Insert at end" },
    }) do
        places[#places + 1] = { where = item.where, label = item.label,
                                possible = articulationInsertRow(item.where) ~= nil }
    end
    return places
end

-- Which row and column each button of a list falls in.
--
-- The lists are written as ROWS: a button carrying sameLine sits beside the one before
-- it, and one without starts a new row. A hidden button takes no place at all -- the
-- button after it moves up into its slot, which is where SameLine puts it anyway.
function buttonGridPlaces(buttonsData)
    local places, row, column = {}, 0, 0
    for index, data in ipairs(buttonsData) do
        if data.hide then
            places[index] = false
        else
            if data.sameLine and row > 0 then
                column = column + 1
            else
                row, column = row + 1, 1
            end
            places[index] = column
        end
    end
    return places
end

-- The grey "(ctrl+e)" written beside a button, or nothing where there is none to write.
--
-- Asked by the drawing and by the measuring both, so the two cannot come to different
-- answers: measured without it, a column was given the room its widest NAME needs and
-- every shortcut in it ran on into the column beside it.
--
-- The first key of the button's key command, as the key commands window has it now: the
-- user's own where they changed it, and nothing where the command has no key left.
function buttonShortcut(data)
    if data.doNotshowShortCut or not data.command then return nil end
    return key_commands.shortcutText(data.command)
end

-- Where each column of a set of button lists begins, measured from the widest entry in it.
--
-- Laid out as rows alone, a row of two short names above a row of two long ones leaves
-- the second button of each starting somewhere else, and a block of buttons reads as a
-- ragged edge rather than as columns. Each column is given the room its widest entry
-- needs and every button in it begins there.
--
-- Measured across all the lists at once, so a column keeps its place across a separator
-- drawn between two of them.
function buttonColumnOffsets(lists)
    local framePadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding())
    local spacingX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing())
    local widest = {}
    for _, buttonsData in ipairs(lists) do
        local places = buttonGridPlaces(buttonsData)
        for index, data in ipairs(buttonsData) do
            local column = places[index]
            if column then
                local width = reaper.ImGui_CalcTextSize(ctx, data.name) + framePadX * 2
                -- And what is written beside it. SameLine with nothing said leaves one
                -- ItemSpacing between the two, which is room this column needs as well.
                local shortcut = buttonShortcut(data)
                if shortcut then
                    width = width + spacingX + reaper.ImGui_CalcTextSize(ctx, shortcut)
                end
                widest[column] = math.max(widest[column] or 0, width)
            end
        end
    end
    local offsets, at = {}, 0
    for column = 1, #widest do
        offsets[column] = at
        at = at + widest[column] + spacingX
    end
    return offsets
end

-- Draws a list of buttons with every column where buttonColumnOffsets put it. startX is
-- where the first column begins, which is wherever the block itself begins.
function createMappingButtonGrid(buttonsData, dontCreateButtons, offsets, startX)
    local places = buttonGridPlaces(buttonsData)
    for index, data in ipairs(buttonsData) do
        local column = places[index]
        local columnX = (column and column > 1 and offsets[column])
            and (startX + offsets[column]) or nil
        createMappingButton(data, dontCreateButtons, columnX)
    end
end

-- A button that offers more than one way in: the plain click goes on doing what it always
-- did, and shift or the right button asks instead. Answers whether the plain click
-- happened, so a caller that has no menu reads exactly as it did before there were any.
local function mappingButtonWithMenu(data)
    local menuId = data.menu and ("mappingMenu" .. data.name) or nil
    local clicked = reaper.ImGui_Button(ctx, data.name)
    local plain = clicked
    if menuId and (clicked and shift
       or reaper.ImGui_IsItemClicked(ctx, reaper.ImGui_MouseButton_Right())) then
        reaper.ImGui_OpenPopup(ctx, menuId)
        plain = false
    end
    if menuId and reaper.ImGui_BeginPopup(ctx, menuId) then
        data.menu()
        if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
        reaper.ImGui_EndPopup(ctx)
    end
    return plain
end

function createMappingButton(data, dontCreateButtons, columnX)
    -- A column that is about another column -- a colour for the group, a colour for the
    -- layer -- has nothing to act on while that column is not in the map. Offered but not
    -- pressable, rather than left out: a row that comes and goes moves the rows under it,
    -- and what the button is for is worth reading before the column it needs exists.
    local needsMissing = data.needs and not features.columnOn(mapping, data.needs)
    local disable = (not devMode and inDevMappings[data.name]) or data.disabled or needsMissing
    if needsMissing and not data.disabledText then
        data.disabledText = (data.tip and data.tip .. "\n\n" or "")
            .. "Add " .. data.needs .. " first: there is nothing to do here without it."
    end
    if disable then 
        reaper.ImGui_BeginDisabled(ctx) 
    end
    
    if disable and inDevMappings[data.name] then
        data.tip = "IN DEVELOPEMENT: " .. data.tip
    end
     
    if disable and data.disabledText then
        data.tip = data.disabledText
    end
    
    if refocusActionData and refocusActionData.name == data.name then  
        refocusActionData.func()
        refocusActionData = false
    end
    
    if not data.hide then
        if data.sameLine and not dontCreateButtons then reaper.ImGui_SameLine(ctx) end
        -- Where this button's column begins, for a list drawn as a grid: SameLine has
        -- left the cursor directly after the button before it, and this moves it out to
        -- the place the column starts. See buttonColumnOffsets.
        if columnX and not dontCreateButtons then
            reaper.ImGui_SetCursorPosX(ctx, columnX)
        end
        local triggerName = data.triggerName and data.triggerName or data.name:gsub("%s", "")

        -- Pressed from the keyboard: the button's key command (key_commands.lua) went down
        -- with exactly its modifiers held. The button says which command and nothing about
        -- its keys, which are the user's to change -- so the key that presses it and the
        -- one written beside it are the same key.
        local keyTriggerTrigger = not disable and not iconPickerIsUp
            and data.command and key_commands.pressed(data.command)

        local doTrigger
        if data.func then
            -- A button that offers more than one way in carries a menu, as the action
            -- buttons do: the plain click goes on doing what it always did, and shift
            -- or the right button asks instead.
            if not dontCreateButtons then
                if mappingButtonWithMenu(data) then doTrigger = true end
            end
            if keyTriggerTrigger then
                doTrigger = true
            end
            if doTrigger then
                if data.refocus then
                    reaper.ImGui_SetKeyboardFocusHere(ctx)
                    refocusActionData = data 
                    refocusButtonFirst = true
                else
                    data.func()
                end
            end
        --elseif data.buttonType == "articulation" then
        --    if reaper.ImGui_Button(ctx, data.name) or ((not data.ctrl and not ctrl or data.ctrl == ctrl) and (not data.shift and not shift or data.shift == shift) and (not data.alt and not alt or data.alt == alt) and (not data.cmd and not cmd or data.cmd == cmd) and keyTriggerTrigger) then 
        --        selectNewArt = true 
        --       #tableInfo = #tableInfo + 1
        --    end
        elseif data.buttonType == "popup" then
            -- A popup button can carry a menu too: the plain press asks what it always
            -- asked, and the menu says where the answer goes.
            if not dontCreateButtons then
                if mappingButtonWithMenu(data) then doTrigger = true end
            end
            if keyTriggerTrigger then
                doTrigger = true
            end
            if doTrigger then
                popup = triggerName
                -- A place chosen from this button's menu belongs to the press that chose
                -- it. A plain press is "wherever it goes by default" again.
                popupInsertWhere = nil
            end
        elseif data.buttonType == "multi" then
            if not dontCreateButtons then 
                if reaper.ImGui_Button(ctx, data.name) then
                    doTrigger = true
                end
            end
            if keyTriggerTrigger then
                doTrigger = true
            end
            if doTrigger then
                if triggerName == "Note realtime" then
                    table.insert(instrumentSettings.realtimeTrigger, {"Note", "", "", ""})
                elseif triggerName == "Channel realtime" then 
                    table.insert(instrumentSettings.realtimeTrigger, {"Channel", nil, "", ""})
                elseif triggerName == "Velocity realtime" then 
                    table.insert(instrumentSettings.realtimeTrigger, {"Velocity", nil, "", ""})
                elseif triggerName == "Note" then
                    local nextNoteNumber = 1
                    for k, v in pairs(mapping) do
                        local noteNumber = mapping_handling.getNoteNumber(k)
                        if noteNumber then
                            if  noteNumber >= nextNoteNumber then
                                nextNoteNumber = noteNumber + 1
                            end
                        end
                    end
                    mapping[triggerName .. nextNoteNumber] = true
                    setFocusOnNewMapping = triggerName .. nextNoteNumber
                    modifierSettings[setFocusOnNewMapping] = "Same"
                    tableInfo[setFocusOnNewMapping] = {}
                else
                    table.insert(mapping[triggerName], #mapping[triggerName] + 1)
                    setFocusOnNewMapping = triggerName .. #mapping[triggerName]
                    modifierSettings[setFocusOnNewMapping] = "Same"
                    tableInfo[setFocusOnNewMapping] = {}
                end
            end
        else
            -- Asked of the registry rather than of the table, because for one or two
            -- columns a map that says nothing has them anyway: see features.columnOn.
            if not features.columnOn(mapping, triggerName) then
                if not dontCreateButtons then 
                    if reaper.ImGui_Button(ctx, data.name) then
                        doTrigger = true
                    end
                end
                if keyTriggerTrigger then
                    doTrigger = true
                end
                if doTrigger then
                    mapping[triggerName] = true
                    setFocusOnNewMapping = data.focusName and data.focusName or data.name
                    -- The columns that come with this one. A group is drawn together on
                    -- the surfaces and has to be drawn in something, so its colour arrives
                    -- with it; the same for a layer. Not forced on: these are the columns
                    -- with a cross of their own, so one tick takes the colour off again.
                    for _, also in ipairs(data.adds or {}) do
                        mapping[also] = true
                    end
                    -- A column that can work itself out says so in the registry, and is
                    -- filled in as it is added rather than left empty: four numbers over a
                    -- map of thirty articulations is work the icons and the names can
                    -- mostly do, and a wrong guess is one keystroke to put right.
                    if data.fillOnAdd and triggerName == auto_articulation.FIELD then
                        fillAutoArticulation()
                    end
                end
            else
                if not dontCreateButtons then 
                    if redCross(triggerName .. "Remove", 20) then
                        undo_redo.commit({tableInfo, mapping})
                        -- Written down as false where saying nothing would read as on, or
                        -- the map would come back with the column it was told to drop.
                        --
                        -- Spelled out rather than as "defaultOn and false or nil", which
                        -- is always nil: false fails the "and" and "or" takes the other
                        -- side every time. That is why Layer color could not be removed --
                        -- it was written out as nothing, and nothing is what the column
                        -- reads as on.
                        if data.defaultOn then
                            mapping[triggerName] = false
                        else
                            mapping[triggerName] = nil
                        end
                    end 
                    setToolTipFunc("Remove " .. data.name .. " from mapping")
                    reaper.ImGui_SameLine(ctx, 20)
                    reaper.ImGui_Text(ctx, data.name)
                end
            end  
        end
        if not dontCreateButtons then 
            setToolTipFunc(data.tip)    
        end
        
        local shortcut = buttonShortcut(data)
        if shortcut and not dontCreateButtons then
            reaper.ImGui_SameLine(ctx)  
            reaper.ImGui_TextColored(ctx, 0x777777FF, shortcut)
            setToolTipFunc(data.tip) 
        end
    end 
    if disable then 
        reaper.ImGui_EndDisabled(ctx)
    end
end

local firstLoop = true
--local shift, cmd, ctrl, alt


function editFirstSelected(firstArticulationScriptOnFirstSelectedTrack)
    if firstArticulationScriptOnFirstSelectedTrack then
        confirmLosingChanges(
            'Edit other articulation script?',
            'Edit articulation script from first selected track?\n\nThis map has changes that are not saved.',
            importTable, firstArticulationScriptOnFirstSelectedTrack,
            'Save and edit')
    end
end


function addmapToSelectedTracks()
    --local focusedWindow = reaper.JS_Window_GetFocus() 
    --addMap.updateMapOnInstrumentsWithMap(mapName, true)  
    --if not overWriteFile_Wait then 
        addMap.addMapToInstruments(mapName) 
    --end
    --reaper.JS_Window_SetFocus(focusedWindow)
end

function updateMapOnTracks()
    --local focusedWindow = reaper.JS_Window_GetFocus() 
    if not imgui_window then
        imgui_window = reaper.JS_Window_GetFocus() 
    end
    --if not overWriteFile_Wait then 
        if addMap.updateMapOnInstrumentsWithMap(mapName) then 
            
            reaper.JS_Window_SetFocus(imgui_window)
        end
    --end
    -- RESET TRACK SELECTION HERE TO ENSURE WE UPDATE MAP. MAYBE VIA EXT STATE
end

function closeApp()
    closeAppWindow = true -- workaround for some reason needed
end

function getReabankMapName(bank)
    local name = ""
    if bank.instrumentSettings.Vendor then 
        name = name .. bank.instrumentSettings.Vendor .. " - "
    end
    if bank.instrumentSettings.Product then 
        name = name .. bank.instrumentSettings.Product .. " - "
    end
    name = name .. bank.mapName
    return name
end

function importReabankFromTbl(bank)
    mapName = getReabankMapName(bank)
    instrumentSettings = bank.instrumentSettings
    tableInfo = bank.tableInfo
    mapping = mapping_handling.createMappingsFromTable(tableInfo)
end

function importReabank(pathes)
    local banks = {}
    for _, path in ipairs(pathes) do
        local newBanks = reabank_converter.ConvertReabank(path)        
        for _, bank in ipairs(newBanks) do
            table.insert(banks, bank)                
        end
    end
    aaa = banks

    if #banks == 0 then 
        return false
    else
        if #banks == 1 then 
            local bank = banks[1]
            importReabankFromTbl(bank)
        else
            banksForImport = banks
            ImportScripts = true
            popup = "Import Articulation Scripts"
        end
        return true
    end
end

-- The formats that are a whole map in one file, by the extension that names them.
--
-- Seven of them now, and every place that used to spell out "articulation scripts,
-- expression maps and reabanks" asks this instead: what mapKindOf will claim, what the
-- tooltip says while a file is over the window, what the Open menu offers, and what the
-- popup lists when a file is none of them. Adding the eighth means adding a line here.
--
-- The two that are not read a row at a time -- the articulation script, which carries
-- this system's own JSON, and the reabank -- bring their own opener. Every other format
-- is a reader module in Functions/Importers that says its own name, extension and place
-- in the order, and the loop below takes it from there.
mapFormats = {
    jsfx = {
        label = "articulation script",
        order = 10,
        -- An articulation script is not read like the others: it carries this system's
        -- own JSON, and importTable already knows how to take it.
        openWith = function(path) return importTable(path) end,
    },
    reabank = {
        label = "Reaticulate reabank",
        order = 30,
        -- Several files are one import, and a bank file can hold several banks, so it
        -- brings its own opener rather than going through importMapFile.
        many = true,
        openWith = function(paths) return importReabank(paths) end,
    },
}
for _, reader in ipairs(mapReaders) do
    -- Everything the Creator needs to know about a format is in the reader's own file.
    mapFormats[reader.ext] = {
        label = reader.label,
        order = reader.order,
        read = reader.read,
        toMap = function(parsed) return reader.toMap(parsed, articulation_icons) end,
        nameFromFile = reader.nameFromFile,
        peek = reader.peek,
    }
end

-- The formats in the order they are shown, which is the order they were added in:
-- this system's own first, then Cubase and Reaticulate, then the rest alphabetically by
-- the program that writes them.
function mapFormatsInOrder()
    local list = {}
    for ext, format in pairs(mapFormats) do
        list[#list + 1] = { ext = ext, format = format }
    end
    table.sort(list, function(a, b) return a.format.order < b.format.order end)
    return list
end

-- "articulation scripts (.jsfx), Cubase expression maps (.expressionmap), ...", for the
-- popup that has to say what this can open.
function mapFormatsSentence()
    local parts = {}
    for _, entry in ipairs(mapFormatsInOrder()) do
        parts[#parts + 1] = entry.format.label .. "s (." .. entry.ext .. ")"
    end
    local last = table.remove(parts)
    return table.concat(parts, ", ") .. " and " .. last
end

-- Brings another program's articulation map in as the map being edited.
--
-- One entry in the file becomes one articulation. What comes across is the names, the
-- keyswitches with the velocities that tell them apart, the order they are listed in --
-- as the Stream Deck index, because that order is the one the program shows them in --
-- and whatever else the format happens to carry: a colour, a group, a delay.
--
-- Cubase's expression maps come through here too. A slot there is atomic -- see
-- cubase_map.lua for why Cubase's groups cannot be read as this system's layers.
function importMapFile(kind, path)
    local format = mapFormats[kind]
    if not format or not format.read then return false end

    local file = io.open(path, "r")
    if not file then
        popupOkTitle = "Could not read that file"
        popupOkDescription = "Nothing could be read from:\n\n" .. tostring(path)
        reaper.ImGui_OpenPopup(ctx, popupOkTitle)
        return false
    end
    local text = file:read("a")
    file:close()

    local parsed, why = format.read(text)
    if not parsed then
        popupOkTitle = "Not a " .. format.label
        popupOkDescription = (why or ("That file could not be read as a " .. format.label .. "."))
            .. "\n\n" .. tostring(path)
        reaper.ImGui_OpenPopup(ctx, popupOkTitle)
        return false
    end

    local made = format.toMap(parsed)
    undo_redo.commit({tableInfo, mapping})
    resetCreator()
    tableInfo = made.tableInfo
    -- Digital Performer keeps no name for the map inside the file, only a vendor's id,
    -- so the file's own name is the only one there is.
    local name = made.mapName
    if not name and format.nameFromFile then
        name = (file_handling.get_last_path_component(path) or ""):gsub("%.[^.]+$", "")
        if name == "" then name = nil end
    end
    mapName = name or mapName
    mapping = mapping_handling.createMappingsFromTable(tableInfo)
    mappingType = mapping_handling.createTableOrderFromUsedMappings(mapping)
    -- An import is a map that has never been saved, so it is not pretending otherwise.
    savedMapSignature = nil
    undo_redo.commit({tableInfo, mapping})

    -- A format that allows several maps in one file, with a file that uses it. Said
    -- plainly rather than quietly opening the first of five.
    if parsed.otherMapCount and parsed.otherMapCount > 0 then
        popupOkTitle = "More than one map in that file"
        popupOkDescription = "That file holds " .. (parsed.otherMapCount + 1) ..
            " maps. The first one was opened.\n\n" .. tostring(path)
        reaper.ImGui_OpenPopup(ctx, popupOkTitle)
    end
    return true
end

-- Which kind of map that file is, or nothing if it is not one.
--
-- Mostly the extension settles it. One format needs the file opened first: a .plist is
-- Apple's general property list, and a preference file is a far more likely thing to
-- find on disk than a Logic articulation set, so a stray one must not be claimed.
function mapKindOf(path)
    local ext = ((path or ""):match("^.+%.(.+)$") or ""):lower()
    local format = mapFormats[ext]
    if not format then return nil end
    if format.peek then
        local file = io.open(path, "r")
        if not file then return nil end
        -- The key sits near the top of an articulation set and a preference file can be
        -- large, so only the beginning is read.
        local head = file:read(4096) or ""
        file:close()
        if not head:find(format.peek, 1, true) then return nil end
    end
    return ext
end

-- Opens a map of any of the kinds this can read, asking first when there is something
-- to lose.
--
-- Dropping a file on the window and choosing one from the Open menu both come through
-- here, so a file opens the same way whichever way it arrived, and there is one place
-- that knows what each kind needs doing to it.
--
-- reabankPaths is for a drop of several reabanks at once; one path is the usual case.
function openMapFile(kind, path, reabankPaths)
    local format = mapFormats[kind]
    if not format then
        popupOkTitle = "Not a map this can open"
        popupOkDescription = "This opens " .. mapFormatsSentence() .. ".\n\n" .. tostring(path)
        reaper.ImGui_OpenPopup(ctx, popupOkTitle)
        return
    end

    -- A reabank is the one format where several files are one import.
    local what = format.many and (reabankPaths or { path }) or path
    local open = format.openWith or function(target) return importMapFile(kind, target) end

    confirmLosingChanges(
        'Open this ' .. format.label .. '?',
        'Open the ' .. format.label .. '.\n\nThis map has changes that are not saved.',
        open, what, 'Save and open')
end

function dropFiles(whereToInsert, rowStart)
    if reaper.ImGui_BeginDragDropTarget(ctx) then
        local rv, peak = reaper.ImGui_AcceptDragDropPayloadFiles(ctx, 0, reaper.ImGui_DragDropFlags_AcceptBeforeDelivery())
        local rv, firstPath = reaper.ImGui_GetDragDropPayloadFile(ctx, 0)
        local ext = firstPath:match("^.+%.(.+)$") or ""

        -- A map opens wherever it is dropped.
        --
        -- The table and the name field claim a drop before this had a say -- they take
        -- any file and use its name -- so an articulation script dropped on the Creator
        -- became an articulation called "Strings.jsfx" instead of opening. A file that
        -- IS a map is almost never meant as a name, so being one wins over where it
        -- landed.
        -- Asked once: for a .plist this opens the file, and this runs every frame the
        -- file is held over the window.
        local droppedKind = mapKindOf(firstPath)
        if droppedKind then whereToInsert = nil end
        
        reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 16))
        if not whereToInsert and droppedKind == "jsfx" then 
            local jsonString = file_handling.readFileForJsonLine(firstPath)        
            if jsonString then
                whereToInsert = "jsfx"
                reaper.ImGui_SetTooltip(ctx,"Release to open the articulation script.")
            end
        elseif not whereToInsert and droppedKind then 
            whereToInsert = droppedKind
            reaper.ImGui_SetTooltip(ctx,"Release to open the " .. mapFormats[droppedKind].label .. ".")
        elseif whereToInsert == "mapName" then
            reaper.ImGui_SetTooltip(ctx,"Release to add map name.\n - Hold down Super to add to exisiting file name.\n - Add Shift to add to before file name.\n - Hold Ctrl to use folder content as articulations.")
        elseif whereToInsert == "articulation" then
            reaper.ImGui_SetTooltip(ctx,"Release to use files as articulations names.")
        end
        reaper.ImGui_PopFont(ctx)

        local rv, count = reaper.ImGui_AcceptDragDropPayloadFiles(ctx)
        if rv then
            local filePathes = {}
            for i = 0, count - 1 do 
                local rv, fileName = reaper.ImGui_GetDragDropPayloadFile(ctx, i)
                if rv and fileName then
                    local droppedFormat = mapFormats[whereToInsert]
                    if droppedFormat and droppedFormat.many then
                        -- Several files, one import. The others in the drop that are not
                        -- of this format are not part of it.
                        local ext = fileName:match("^.+%.(.+)$") or ""
                        if ext:lower() == whereToInsert then 
                            table.insert(filePathes, fileName)
                        end
                    elseif droppedFormat then 
                        -- One at a time: each is a whole map, so a second would only
                        -- throw the first away.
                        droppedMap = { kind = whereToInsert, path = fileName }
                        break
                    elseif whereToInsert == "mapName" then 
                        if not mapName then mapName = "" end
                        if cmd then  
                            if shift then
                                mapName = file_handling.get_last_path_component(fileName) .. " - " .. mapName  
                            else
                                mapName = mapName .. " - " .. file_handling.get_last_path_component(fileName)
                            end
                        else
                            mapName = file_handling.get_last_path_component(fileName)
                        end
                        
                        if ctrl then 
                            if file_handling.path_is_directory(fileName) then 
                                whereToInsert = "articulation" 
                                tableInfo = {}
                            end
                        else
                            break;
                        end
                    end
                    if whereToInsert == "articulation" then
                        if file_handling.path_is_directory(fileName) then 
                            local i = 0 
                            while true do
                                local file = reaper.EnumerateFiles(fileName, i)
                                if not file then break end
                                if not file_handling.path_is_directory(file) then 
                                    table.insert(filePathes, file)
                                end
                                i = i + 1
                            end
                        else
                            table.insert(filePathes, file_handling.get_last_path_component(fileName)) 
                        end
                    end 
                end
                --table.insert(widgets.dragdrop.files, filename)
            end
            if whereToInsert == "articulation" then 
                if not rowStart then rowStart = 1 end
                local simpleFileNames = file_handling.strip_common_parts(filePathes)
                for i, p in ipairs(simpleFileNames) do
                    if #simpleFileNames > 1 then 
                        tableInfo[i + rowStart - 1] = {["Title"] = p, ["Channel"] = i}
                    else
                        tableInfo[i + rowStart - 1] = {["Title"] = p}
                    end
                end
                mapping.Channel = true
            end

            local droppedFormat = mapFormats[whereToInsert]
            if droppedFormat and droppedFormat.many and #filePathes > 0 then 
                droppedMap = { kind = whereToInsert, paths = filePathes }
            end
        end
        reaper.ImGui_EndDragDropTarget(ctx)
    end

    -- Acted on after the drop target is closed rather than inside it.
    --
    -- Every one of these replaces the map that is open, so each asks first when there is
    -- something to lose -- the same question New, Open and Close ask. The question opens
    -- a popup, and a popup opened from inside a drag-and-drop target is opened in the
    -- middle of something else; done here it is just a popup like any other.
    if droppedMap then
        local dropped = droppedMap
        droppedMap = nil
        openMapFile(dropped.kind, dropped.path, dropped.paths)
    end
end


--------------------------------------------------------------------------------
-- The delay measurement, drawn
--------------------------------------------------------------------------------
-- What each run of the last measurement heard, for when an answer looks wrong: the sound,
-- the pitch of each note where a transition was read, where each note went into the
-- articulation script and where it came out to the instrument, and where the answer was
-- read. Put up by itself after measuring when the Delay heading's Debug mode is on, and
-- after measuring what the track is set to, which is only ever done to be looked at.
--
-- An articulation's runs are drawn together, one over the other -- every pitch and velocity
-- it was measured at, each in a colour of its own -- the way its delay is the average of all
-- of them. One run is picked: it is drawn brightest, with its notes and its pitches, and the
-- graph's top half plays it from where it is clicked, its bottom half puts its point there.

local DELAY_GRID, DELAY_BACK, DELAY_EDGE = 0x22262CFF, 0x11141AFF, 0x44484FFF
-- A colour for each run of an articulation: none of them the green of the average, the
-- yellow of the playhead or the red of something that went wrong.
local DELAY_RUNS = { 0x66CCFFFF, 0xFFAA55FF, 0xDD99FFFF, 0xFF88BBFF, 0x55DDDDFF, 0xCCBB88FF,
                     0x8899FFFF, 0xFFCC99FF }
local DELAY_BANDS = { 0xCC88FFAA, 0x88FFCCAA, 0xFFDD66AA, 0xFF7799AA, 0x77AAFFAA, 0xBBBBBBAA }
local DELAY_SENT, DELAY_PASSED = 0x777777FF, 0xEEEEEEFF
local DELAY_ANSWER, DELAY_RAW, DELAY_WRONG = 0x66FF66FF, 0xCC88FF88, 0xFF6666FF
local DELAY_PLAYHEAD = 0xFFDD33FF
-- The accent ReaFXtive marks a place to drag with: the graph's foot, and the list the keys walk.
local DELAY_ACCENT = 0x50AAFFFF
-- How short the graph can be dragged, and how tall it starts out.
local DELAY_GRAPH_LEAST, DELAY_GRAPH_START = 80, 260
-- The line across the graph's middle: above it a click plays, below it a click sets the point.
local DELAY_HALF = 0xFFFFFF30

-- A colour at another opacity, 0 to 255.
local function delayFaded(colour, alpha)
    return (colour & 0xFFFFFF00) | (math.floor(alpha) & 0xFF)
end

local function delayRunColour(r)
    return DELAY_RUNS[(r - 1) % #DELAY_RUNS + 1]
end

-- The runs, gathered as their answers are: an articulation and a kind to a group, in the
-- order they were made. delay_measure.summarize keys them the same way.
local function delayRecordGroups(records)
    local groups, byKey = {}, {}
    for _, rec in ipairs(records or {}) do
        local key = tostring(rec.row) .. "/" .. tostring(rec.kind)
        local group = byKey[key]
        if not group then
            group = { row = rec.row, kind = rec.kind, title = rec.title, records = {} }
            byKey[key] = group
            groups[#groups + 1] = group
        end
        group.records[#group.records + 1] = rec
    end
    return groups
end

-- What a group's runs answered, all together: their average, which is what the Delay column
-- is given, how many answers it is of, and the earliest and the latest of them.
local function delayGroupAverage(group)
    local times, low, high = {}, nil, nil
    for _, rec in ipairs(group.records) do
        for _, a in ipairs(rec.answers or {}) do
            if a.ms then
                times[#times + 1] = a.ms
                low, high = math.min(low or a.ms, a.ms), math.max(high or a.ms, a.ms)
            end
        end
    end
    local ms, count = delay_measure.gather(times)
    return ms, count or 0, low, high
end

local function delayGroupLabel(g, group)
    local label = string.format("%d. %s  %s", g, tostring(group.title or "?"), tostring(group.kind or ""))
    local ms, count = delayGroupAverage(group)
    if not ms then return label, nil end
    return label, string.format("%.0f ms", ms) .. (count > 1 and string.format(" (%d)", count) or "")
end

-- A run as the table names it: the velocity it was played at, and its pitch -- or the pitches
-- a phrase went from and to.
local function delayRunLabel(rec)
    local parts = {}
    if rec.velocity then parts[#parts + 1] = "v" .. rec.velocity end
    local last = rec.passes and rec.passes[#rec.passes]
    local notes = last and last.notes or {}
    local first, final = notes[1], notes[#notes]
    if first and final and first.pitch and final.pitch and first.pitch ~= final.pitch then
        parts[#parts + 1] = delay_measure.noteName(first.pitch) .. "-" .. delay_measure.noteName(final.pitch)
    elseif first and first.pitch then
        parts[#parts + 1] = delay_measure.noteName(first.pitch)
    elseif rec.pitch then
        parts[#parts + 1] = delay_measure.noteName(rec.pitch)
    end
    return #parts > 0 and table.concat(parts, " ") or "run"
end

-- How long one of a run's buckets is, in milliseconds.
local function delayRunMs(rec)
    local last = rec.passes and rec.passes[#rec.passes]
    return rec.ms or (last and last.ms) or 1
end

-- One curve, a point a pixel at most. A run can be twelve thousand buckets long and ten
-- pitch bands wide, and a line a bucket would be that many calls every frame the window is
-- up, for no more than the width can show. Each point is the loudest bucket under it, so a
-- sound narrower than a pixel still shows. `top` is drawn at `fill` of the height. `skip`
-- buckets at the start are before the graph's left edge, and are not drawn.
local function drawDelayCurve(draw, curve, x, y, width, height, longest, top, fill, colour, skip)
    skip = math.max(0, math.floor(skip or 0))
    local count = #curve
    local step = math.max(1, longest / math.max(1, math.floor(width)))
    local lastX, lastY
    local column = 0
    while true do
        local from = skip + math.floor(column * step) + 1
        if from > count then break end
        local to = math.min(count, skip + math.floor((column + 1) * step))
        local most = 0
        for b = from, to do
            local value = curve[b] or 0
            if value > most then most = value end
        end
        local px = x + width * ((from - 1 - skip) / longest)
        local py = y + height - height * fill * math.min(1, most / top)
        if lastX then reaper.ImGui_DrawList_AddLine(draw, lastX, lastY, px, py, colour) end
        lastX, lastY = px, py
        column = column + 1
    end
end

-- Where a run's graph starts, in milliseconds from the start of its recording: where its first
-- measured note reached the instrument, which is what every answer is timed from. What was
-- before it -- the silence before an attack, a repeat's first strike, a phrase's first note --
-- is left off, and a time on the graph is a time after the note.
local function delayRunOrigin(rec)
    local last = rec and rec.passes and rec.passes[#rec.passes]
    if not last then return 0 end
    local marks = delay_measure.marksOf(last)
    local mark = marks[(rec.measured and rec.measured[1]) or 1]
    if not (mark and mark >= 0) then return 0 end
    return mark * delayRunMs(rec)
end

-- Which row a group's notes are sent by, by its kind: the group's own where it has a row of its
-- own, and otherwise the kind of the row that takes them -- a repeat, where first notes and
-- repeats share a row, goes with the first notes. Then whose answers that row is sent with, as
-- lanesFor says it: that kind's, or where a lane's kind has none, the first notes'. A row
-- measured as it is laid out is sent with its own kind's, answered or not.
local function delaySentBy(group)
    local entry = delayMeasureLanes and delayMeasureLanes[group.row]
    local rec = group.records[1]
    local position = entry and entry.original.Position or (rec and rec.position) or ""
    local kind = delay_measure.ownRow(entry and entry.split, position, group.kind) and group.kind
        or delay_measure.kindsFor(position)[1]
    if not entry then return kind, kind end
    local answered = #delay_measure.answersByVelocity(delayMeasureRecords, group.row, kind) > 0
    return kind, answered and kind or delay_measure.kind.first
end

-- The delay a run of a group is sent with: the one set by hand for the row it is sent by, or
-- what that row's runs answered -- its band of velocities, where it is split on velocity, or
-- else all of them. With whether it was set by hand, the lane's key as lanesFor names it, the
-- velocities the lane takes, and the kind whose answers it is -- `from`, as lanesFor has it,
-- which a delay set by hand for it is kept under.
local function delayLaneDelayFor(group, rec)
    local entry = delayMeasureLanes and delayMeasureLanes[group.row]
    local kind, from = delaySentBy(group)
    local key, band = "all", nil
    if entry then
        key, band = delay_measure.laneOf(entry.split, entry.original.Position, kind,
            entry.low, entry.high, rec and rec.velocity)
    end
    local hand = delayByHandOf(group.row, from, key)
    if hand then return hand, true, key, band, from end
    local answers = delay_measure.answersByVelocity(delayMeasureRecords, group.row, from)
    if band and key ~= "all" then
        return delay_measure.bandDelay(answers, band), false, key, band, from
    end
    if from == group.kind then return (delayGroupAverage(group)), false, key, band, from end
    return delay_measure.allOf(answers), false, key, band, from
end

-- Where a run is cut by the delay it is sent with, in seconds from the start of its recording:
-- the delay after where its note reached the instrument.
local function delayRunCut(group, rec)
    return (delayRunOrigin(rec) + ((delayLaneDelayFor(group, rec)) or 0)) / 1000
end

-- Which of a run's answers a moment on its graph belongs to: the note measured whose stretch
-- holds it -- a phrase's moves each from halfway after the note before, as they are read --
-- or the one note an attack or a repeat measures. `bucket` is in the run's own buckets from
-- its first note. nil where the run measured nothing it could put a point on.
local function delayAnswerAt(rec, bucket)
    local last = rec.passes and rec.passes[#rec.passes]
    if not last then return nil end
    local marks = delay_measure.marksOf(last)
    local measured = {}
    for _, a in ipairs(rec.answers or {}) do
        if a.note and a.mark then measured[#measured + 1] = a end
    end
    table.sort(measured, function(p, q) return p.note < q.note end)
    local found = measured[1]
    for i = 2, #measured do
        local a = measured[i]
        if bucket >= ((marks[a.note - 1] or a.mark) + a.mark) / 2 then found = a end
    end
    return found
end

-- Where the note playing at `at` milliseconds into a run's recording reached the instrument,
-- in milliseconds: the last of the notes it measured to have reached it by then, or its first
-- before any has. What a time on the graph is said from.
local function delayNoteBefore(rec, at)
    local last = rec and rec.passes and rec.passes[#rec.passes]
    if not last then return 0 end
    local marks, ms, best = delay_measure.marksOf(last), delayRunMs(rec), nil
    for _, note in ipairs(rec.measured or { 1 }) do
        local mark = marks[note]
        if mark and mark >= 0 and mark * ms <= at and (not best or mark * ms > best) then best = mark * ms end
    end
    return best or delayRunOrigin(rec)
end

-- What the modifier that sets the delay itself on the graph is called where this runs.
local function delayCommandKeyName()
    local os = reaper.GetOS and tostring(reaper.GetOS()) or ""
    return (os:match("^OSX") or os:match("^macOS")) and "cmd" or "ctrl"
end

-- An articulation's runs on one time line, each from where its first measured note reached the
-- instrument -- the left edge, so a time on the graph is a time after the note -- and on one
-- scale, so a softer run shows softer. Run `chosen` is the one picked: drawn over the others
-- and brightest, with its notes, its pitches, and after each of its notes the delay its lane
-- is sent with. What is playing, if it is one of these runs, is a line moving along them:
-- `playingPath` and `playingAt` as delay_measure.clipPlaying says them.
--
-- A click in the top half plays the picked run from there. One in the bottom half puts the
-- picked run's point there by hand, for the note whose stretch it is in, and the group's
-- average and the delays the measurement wrote follow; a right-click there takes it away. With
-- cmd held -- ctrl on Windows -- the bottom half sets the delay itself, the line every run of
-- the lane is cut at, in place of the average; a right-click gives it back to the average.
local function drawDelayGroupGraph(group, chosen, width, height, playingPath, playingAt)
    local draw = reaper.ImGui_GetWindowDrawList(ctx)
    local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
    local clicked = reaper.ImGui_InvisibleButton(ctx, "##delayRecordGraph", width, height)
    local rightClicked = reaper.ImGui_IsItemClicked(ctx, reaper.ImGui_MouseButton_Right())
    local hovered = reaper.ImGui_IsItemHovered(ctx)
    local byCommand = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl()) == true
    reaper.ImGui_DrawList_AddRectFilled(draw, x, y, x + width, y + height, DELAY_BACK)
    reaper.ImGui_DrawList_AddRect(draw, x, y, x + width, y + height, DELAY_EDGE)

    -- One time line for them all, in milliseconds from each run's own note, and one scale.
    local origins, span, loudest = {}, 0, 0
    for r, rec in ipairs(group.records) do
        origins[r] = delayRunOrigin(rec)
        for _, pass in ipairs(rec.passes or {}) do
            span = math.max(span, #(pass.curve or {}) * delayRunMs(rec) - origins[r])
            loudest = math.max(loudest, pass.peak or 0)
        end
    end
    local picked = group.records[chosen]
    if span <= 0 then
        local why = picked and picked.unreachable
        reaper.ImGui_DrawList_AddText(draw, x + 8, y + 8, DELAY_SENT,
            why and ("Not measured: " .. tostring(why)) or "Nothing was recorded.")
        return
    end
    if loudest <= 0 then loudest = 1 end
    local function across(t) return x + width * (t / span) end
    local middle = y + height * 0.5
    local pickedLast = picked and picked.passes and picked.passes[#picked.passes]
    local pickedMs = picked and delayRunMs(picked) or 1
    local origin = origins[chosen] or 0

    -- Where the mouse is, in milliseconds from the picked run's note and from the start of its
    -- recording, and which half.
    local mx, my = reaper.ImGui_GetMousePos(ctx)
    local t = math.max(0, (mx - x) / width * span)
    local at = t + origin
    local onTop = my < middle
    local playingPass, playingRec, playingRun
    for r, rec in ipairs(group.records) do
        for _, pass in ipairs(rec.passes or {}) do
            if playingPath and pass.clip == playingPath then playingPass, playingRec, playingRun = pass, rec, r end
        end
    end
    -- The delay the picked run's lane is sent with: set by hand, or the average -- another
    -- kind's, where its notes go to that kind's row.
    local laneMs, laneByHand, laneKey, _, laneFrom = delayLaneDelayFor(group, picked)

    if clicked and onTop and pickedLast then
        -- The picked run from where the click landed: the pass of it that is playing -- a
        -- repeat's note alone -- or else the last, whose notes are the ones marked. A clip
        -- starts with the first note, before the graph does.
        local pass = (playingRec == picked and playingPass) or pickedLast
        delayMeasurePlayback = nil
        delay_measure.playClip(pass.clip, at / 1000)
    elseif (clicked or rightClicked) and not onTop and pickedLast then
        if byCommand then
            -- The delay itself, from the note playing where it was clicked: for the row the
            -- picked run's notes are sent by, which is the delay they are heard with.
            local kinds = delayMeasureByHand[group.row] or {}
            delayMeasureByHand[group.row] = kinds
            kinds[laneFrom] = kinds[laneFrom] or {}
            kinds[laneFrom][laneKey] = clicked and math.max(0, at - delayNoteBefore(picked, at)) or nil
            rereadDelayMeasurement(true, { row = group.row, kind = laneFrom, key = laneKey })
        else
            local a = delayAnswerAt(picked, at / pickedMs)
            if a then
                delay_measure.setAnswer(picked, a.note, clicked and (at - a.mark * pickedMs) or nil)
                rereadDelayMeasurement(true)
            end
        end
    end

    reaper.ImGui_DrawList_PushClipRect(draw, x, y, x + width, y + height, true)

    -- The half the mouse is over, faintly lit: it is what says what a click there does.
    if hovered then
        reaper.ImGui_DrawList_AddRectFilled(draw, x, onTop and y or middle, x + width,
            onTop and middle or (y + height), 0xFFFFFF08)
    end

    -- A line every hundred milliseconds after the note, a stronger one every second; and one
    -- across the middle, where playing gives way to setting the point.
    for line = 0, span, 100 do
        local gx = across(line)
        reaper.ImGui_DrawList_AddLine(draw, gx, y, gx, y + height,
            (line % 1000 == 0) and DELAY_EDGE or DELAY_GRID)
    end
    reaper.ImGui_DrawList_AddLine(draw, x, middle, x + width, middle, DELAY_HALF)

    -- The picked run's pitches, a colour each where there is more than one to tell apart --
    -- each pitch the colour of its band, and its name over its note in it too.
    local pitchColour, pitches = {}, 0
    for _, note in ipairs(pickedLast and pickedLast.notes or {}) do
        if note.pitch and not pitchColour[note.pitch] then
            pitches = pitches + 1
            pitchColour[note.pitch] = DELAY_BANDS[(pitches - 1) % #DELAY_BANDS + 1]
        end
    end
    if pitches < 2 then pitchColour = {} end

    -- A curve that starts `start` milliseconds into the picked run's recording, from its note.
    local function fromNote(curve, start, top, fill, colour)
        local onGraph = start - origin
        drawDelayCurve(draw, curve, across(math.max(0, onGraph)), y, width, height, span / pickedMs,
            top, fill, colour, onGraph < 0 and (-onGraph / pickedMs) or 0)
    end

    -- A phrase's moves as they were read: each note's harmonics over the stretch its move was
    -- read in, the two of a move on one scale, since what is read is the sound moving from
    -- one to the other. Where there was no sound to read them in, its pitch bands, each on
    -- its own scale: what is compared is when each comes up and dies away.
    if pickedLast then
        local heardAny = false
        for j, heard in pairs(pickedLast.partials or {}) do
            local before, here = pickedLast.notes and pickedLast.notes[j - 1], pickedLast.notes and pickedLast.notes[j]
            local most = 0
            for _, curve in ipairs({ heard.from or {}, heard.to or {} }) do
                for n = 1, #curve do if (curve[n] or 0) > most then most = curve[n] end end
            end
            if most > 0 and before and here then
                heardAny = true
                local start = (heard.first or 0) * pickedMs
                fromNote(heard.from or {}, start, most, 0.9, pitchColour[before.pitch] or DELAY_SENT)
                fromNote(heard.to or {}, start, most, 0.9, pitchColour[here.pitch] or DELAY_PASSED)
            end
        end
        if not heardAny then
            for b, band in ipairs(pickedLast.bands or {}) do
                local most = 0
                for n = 1, #band do if (band[n] or 0) > most then most = band[n] end end
                if most > 0 then
                    fromNote(band, 0, most, 0.9, DELAY_BANDS[(b - 1) % #DELAY_BANDS + 1])
                end
            end
        end
    end

    -- Every run's level, in its colour: the others faint, the picked one over them. A repeat
    -- is its note alone and then with the repeat, the note alone the fainter of the two.
    local function levels(r, rec, bright)
        local colour = delayRunColour(r)
        local passes = rec.passes or {}
        local recMs = delayRunMs(rec)
        for which, pass in ipairs(passes) do
            local alpha = bright and 0xFF or 0x70
            if which < #passes then alpha = bright and 0x90 or 0x40 end
            drawDelayCurve(draw, pass.curve or {}, x, y, width, height, span / recMs,
                loudest, 1, delayFaded(colour, alpha), origins[r] / recMs)
        end
    end
    for r, rec in ipairs(group.records) do
        if r ~= chosen then levels(r, rec, false) end
    end
    if picked then levels(chosen, picked, true) end

    -- The picked run's notes: grey where each went into the articulation script, white where
    -- it came out to the instrument, which is where its answer is timed from. The ones before
    -- the graph starts are not on it.
    for i, note in ipairs(pickedLast and pickedLast.notes or {}) do
        local sent = pickedLast.sentAt and pickedLast.sentAt[i]
        local passed = pickedLast.passedAt and pickedLast.passedAt[i]
        if sent and sent >= 0 and sent * pickedMs >= origin then
            local sx = across(sent * pickedMs - origin)
            reaper.ImGui_DrawList_AddLine(draw, sx, y, sx, y + height, DELAY_SENT)
        end
        if passed and passed >= 0 and passed * pickedMs >= origin then
            local px = across(passed * pickedMs - origin)
            reaper.ImGui_DrawList_AddLine(draw, px, y, px, y + height, DELAY_PASSED)
        end
        local mark = (passed and passed >= 0) and passed or sent
        if mark and mark >= 0 and mark * pickedMs >= origin and note.pitch then
            reaper.ImGui_DrawList_AddText(draw, across(mark * pickedMs - origin) + 3, y + 2,
                pitchColour[note.pitch] or DELAY_PASSED, delay_measure.noteName(note.pitch))
        end
    end

    -- What each run answered, a line in its colour: the picked run's brightest, with how much
    -- it is and whether it was put in by hand. By hand, what the curves read is a faint line
    -- beside it; read by the bands, so is where they crossed before the time they take to
    -- notice was taken off.
    local function answers(r, rec, bright)
        local colour = delayRunColour(r)
        local recMs = delayRunMs(rec)
        for _, a in ipairs(rec.answers or {}) do
            if a.ms and a.mark then
                local ax = across(a.mark * recMs + a.ms - origins[r])
                if bright then
                    local raw = (a.byHand and a.read) or ((a.lag and a.lag > 0) and (a.ms + a.lag)) or nil
                    if raw then
                        local rx = across(a.mark * recMs + raw - origins[r])
                        reaper.ImGui_DrawList_AddLine(draw, rx, y, rx, y + height,
                            a.byHand and delayFaded(colour, 0x60) or DELAY_RAW)
                    end
                    reaper.ImGui_DrawList_AddLine(draw, ax, y, ax, y + height, colour, 2)
                    reaper.ImGui_DrawList_AddText(draw, ax + 3, y + height - 18, colour,
                        string.format("%.0f ms", a.ms) .. (a.byHand and " by hand" or ""))
                else
                    reaper.ImGui_DrawList_AddLine(draw, ax, y, ax, y + height, delayFaded(colour, 0x90))
                end
            end
        end
    end
    for r, rec in ipairs(group.records) do
        if r ~= chosen then answers(r, rec, false) end
    end
    if picked then answers(chosen, picked, true) end

    -- The delay the picked run's lane is sent with, green -- what the Delay column is given,
    -- where every run of the lane is cut -- after each note the picked run measured, to be seen
    -- against what each run read there.
    local labelled = false
    local function laneLine(gx)
        reaper.ImGui_DrawList_AddLine(draw, gx, y, gx, y + height, delayFaded(DELAY_ANSWER, 0xAA))
        if not labelled then
            reaper.ImGui_DrawList_AddText(draw, gx + 3, y + height - 34, DELAY_ANSWER,
                string.format(laneByHand and "set by hand %.0f ms"
                    or (laneFrom == group.kind and "average %.0f ms" or "sent with %.0f ms"), laneMs))
            labelled = true
        end
    end
    for _, a in ipairs(laneMs and picked and picked.answers or {}) do
        if a.mark then laneLine(across(a.mark * pickedMs + laneMs - origin)) end
    end
    if laneMs and not labelled then laneLine(across(laneMs)) end

    -- Where what is playing has got to, on the same time line: from the note of the run it is.
    if playingPass and playingAt then
        local since = playingAt * 1000 - (origins[playingRun] or 0)
        local px = across(since)
        reaper.ImGui_DrawList_AddLine(draw, px, y, px, y + height, DELAY_PLAYHEAD, 2)
        reaper.ImGui_DrawList_AddText(draw, px + 4, y + 20, DELAY_PLAYHEAD, string.format("%.0f ms", since))
    end

    -- Where the mouse is, how long after the note playing there, and what a click would do.
    if hovered then
        reaper.ImGui_DrawList_AddLine(draw, mx, y, mx, y + height, 0xFFFFFF44)
        local command = delayCommandKeyName()
        local hint
        if not pickedLast then
            hint = nil
        elseif onTop then
            hint = "click: play from here"
        elseif byCommand then
            hint = "click: set the delay here" .. (laneByHand and ", right-click: back to the average" or "")
        else
            local a = delayAnswerAt(picked, at / pickedMs)
            hint = (a and ("click: put the point here" .. (a.byHand and ", right-click: take it away" or "")
                .. ", ") or "") .. command .. "-click: set the delay"
        end
        local top = (onTop and y or middle) + 4
        local since = pickedLast and (at - delayNoteBefore(picked, at)) or t
        reaper.ImGui_DrawList_AddText(draw, mx + 4, top, 0xFFFFFFBB, string.format("%.0f ms", since))
        if hint then reaper.ImGui_DrawList_AddText(draw, mx + 4, top + 16, 0xFFFFFF99, hint) end
    end

    reaper.ImGui_DrawList_PopClipRect(draw)
end

-- A run's buttons, in its colour, at the head of its rows in the table: Play for what it
-- measured, and for a repeat Alone as well, the note without its repeat. The one playing says
-- Stop, and playing a run picks it. Played with SWS's preview (see delay_measure's Listening
-- back), so without SWS they are greyed; a pass with no clip -- nothing heard, or the file
-- gone -- is greyed too.
local function drawDelayRunPlayers(rec, r, playingPath, canPlay)
    local passes = rec.passes or {}
    local colour = delayRunColour(r)
    -- The pass that was measured first, then the others.
    local order = {}
    if #passes > 0 then order[1] = #passes end
    for which = 1, #passes - 1 do order[#order + 1] = which end
    for n, which in ipairs(order) do
        local pass = passes[which]
        if n > 1 then reaper.ImGui_SameLine(ctx) end
        local measured = which == #passes
        local isPlaying = playingPath ~= nil and pass.clip == playingPath
        local there = pass.clip ~= nil and reaper.file_exists(pass.clip)
        local label = measured and "Play" or (#passes == 2 and "Alone" or ("Pass " .. which))
        local id = measured and ("##delayRecordPlay" .. r) or ("##delayRecordPass" .. r .. "-" .. which)
        local strength = measured and 0x60 or 0x30
        reaper.ImGui_BeginDisabled(ctx, not (canPlay and there))
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), delayFaded(colour, strength))
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), delayFaded(colour, strength + 0x30))
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), delayFaded(colour, strength + 0x60))
        if reaper.ImGui_Button(ctx, (isPlaying and "Stop" or label) .. id) then
            delayMeasureRun = r
            -- A run played by hand ends whatever the keys had playing.
            delayMeasurePlayback = nil
            if isPlaying then delay_measure.stopClip() else delay_measure.playClip(pass.clip, 0) end
        end
        reaper.ImGui_PopStyleColor(ctx, 3)
        reaper.ImGui_EndDisabled(ctx)
        if not canPlay then
            setToolTipFunc("Listening back needs the SWS extension.")
        elseif not there then
            setToolTipFunc("Nothing of this pass was kept to listen to: nothing was\n" ..
                "heard, or the recording has been cleared away since.")
        elseif measured then
            setToolTipFunc("Listen to what this run played, with a line along the curves\n" ..
                "where it has got to. Click the graph's top half to play from there.")
        else
            setToolTipFunc("Listen to the note alone, without its repeat: what the\n" ..
                "repeat is told apart from.")
        end
    end
end

-- The runs as numbers, under the graph: a row a note, each run's first row with its buttons
-- and its name in its colour, which picks it. Per note, when it went in and came out, what
-- velocity it was sent at against what the row sends, what was read, and how. `height` tall,
-- scrolling within it with its headings held, so the graph above stays where it is.
local function drawDelayGroupTable(group, playingPath, height)
    local canPlay = delay_measure.canPlay()
    local flags = reaper.ImGui_TableFlags_Borders() | reaper.ImGui_TableFlags_RowBg()
        | reaper.ImGui_TableFlags_SizingFixedFit() | reaper.ImGui_TableFlags_ScrollY()
    if not reaper.ImGui_BeginTable(ctx, "delayRecordNotes", 8, flags, 0, height) then return end
    reaper.ImGui_TableSetupScrollFreeze(ctx, 0, 1)
    reaper.ImGui_TableSetupColumn(ctx, "Listen")
    reaper.ImGui_TableSetupColumn(ctx, "Run")
    reaper.ImGui_TableSetupColumn(ctx, "Note")
    reaper.ImGui_TableSetupColumn(ctx, "Into script (ms)")
    reaper.ImGui_TableSetupColumn(ctx, "To instrument (ms)")
    reaper.ImGui_TableSetupColumn(ctx, "Velocity out")
    reaper.ImGui_TableSetupColumn(ctx, "Answer (ms)")
    reaper.ImGui_TableSetupColumn(ctx, "")
    reaper.ImGui_TableHeadersRow(ctx)
    for r, rec in ipairs(group.records) do
        local colour = delayRunColour(r)
        local last = rec.passes and rec.passes[#rec.passes]
        local ms = delayRunMs(rec)
        local byNote = {}
        for _, a in ipairs(rec.answers or {}) do if a.note then byNote[a.note] = a end end
        local notes = last and last.notes or {}
        for i = 1, math.max(1, #notes) do
            reaper.ImGui_TableNextRow(ctx)
            reaper.ImGui_TableNextColumn(ctx)
            if i == 1 then drawDelayRunPlayers(rec, r, playingPath, canPlay) end
            reaper.ImGui_TableNextColumn(ctx)
            if i == 1 then
                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colour)
                if reaper.ImGui_Selectable(ctx, delayRunLabel(rec) .. "##delayRun" .. r, r == delayMeasureRun) then
                    delayMeasureRun = r
                    delayMeasureSide = "runs"
                end
                -- Walked to with the keys: brought into view.
                if r == delayMeasureRun and delayMeasureScrollTo == "runs" then
                    reaper.ImGui_SetScrollHereY(ctx, 0.5)
                    delayMeasureScrollTo = nil
                end
                reaper.ImGui_PopStyleColor(ctx)
                setToolTipFunc("Pick this run: it is drawn brightest, and the graph's\n" ..
                    "halves play it and put its point where they are clicked.")
            end
            reaper.ImGui_TableNextColumn(ctx)
            local note = notes[i]
            if not note then
                if rec.unreachable then
                    reaper.ImGui_TextColored(ctx, DELAY_WRONG, "Not measured: " .. tostring(rec.unreachable))
                else
                    reaper.ImGui_TextDisabled(ctx, "Nothing was recorded.")
                end
            else
                local sent = last.sentAt and last.sentAt[i]
                local passed = last.passedAt and last.passedAt[i]
                local seen = last.passedVelocity and last.passedVelocity[i]
                local a = byNote[i]
                reaper.ImGui_Text(ctx, delay_measure.noteName(note.pitch) .. "  v" .. tostring(note.velocity or ""))
                reaper.ImGui_TableNextColumn(ctx)
                reaper.ImGui_Text(ctx, (sent and sent >= 0) and string.format("%.1f", sent * ms) or "-")
                reaper.ImGui_TableNextColumn(ctx)
                if passed and passed >= 0 then
                    reaper.ImGui_Text(ctx, string.format("%.1f", passed * ms))
                else
                    reaper.ImGui_TextDisabled(ctx, "not seen")
                end
                reaper.ImGui_TableNextColumn(ctx)
                local velocityText = (seen and seen >= 0) and tostring(math.floor(seen)) or "-"
                if a and a.expectVelocity then velocityText = velocityText .. "  (row: " .. a.expectVelocity .. ")" end
                reaper.ImGui_Text(ctx, velocityText)
                reaper.ImGui_TableNextColumn(ctx)
                if a and a.ms then
                    reaper.ImGui_TextColored(ctx, colour, string.format("%.1f", a.ms))
                elseif a then
                    reaper.ImGui_TextColored(ctx, DELAY_WRONG, "none")
                else
                    reaper.ImGui_TextDisabled(ctx, "not measured")
                end
                reaper.ImGui_TableNextColumn(ctx)
                if a and a.byHand then
                    reaper.ImGui_TextDisabled(ctx, a.read and string.format("by hand; the curves read %.1f", a.read)
                        or ("by hand; the curves read nothing: " .. tostring(a.readWhy)))
                elseif a and a.why then
                    reaper.ImGui_TextDisabled(ctx, tostring(a.why))
                elseif a and a.lag and a.lag > 0 then
                    reaper.ImGui_TextDisabled(ctx, string.format("by pitch, %.1f ms of band lag taken off", a.lag))
                elseif a and a.how == "harmonics" then
                    reaper.ImGui_TextDisabled(ctx, "by the notes' harmonics")
                elseif a and a.how then
                    reaper.ImGui_TextDisabled(ctx, "by " .. tostring(a.how))
                end
            end
        end
    end
    reaper.ImGui_EndTable(ctx)
end

-- What the last measurement left in the Delay column, row by row: the row's own table, its
-- title, and every text the measurement has left in its Delay -- the answer, or whatever was
-- there when the row could not be read, and each answer a later reading gave it. A later
-- reading moves a delay only while the row is the same row and its Delay still says one of
-- those. One somebody has typed over is theirs.
--
-- The title as well as the table, and every text rather than the last: undo puts back
-- copies, so after one the row is a different table with the same title, and undoing a
-- reading puts back the text the one before it left.
delayMeasureWrote = {}

-- A Delay as the text it is compared as. A row nothing was ever typed in has none.
function delayMeasureText(value)
    return tostring(value or "")
end

-- What the measurement remembers of a row it left, so a later reading can tell whether the
-- row is still its own.
function delayMeasureLeft(info)
    return { info = info, title = info.Title,
             left = { [delayMeasureText(info.Delay)] = true } }
end

-- Where a row is in the table now, found by its table: lanes put in above it move it down.
function delayRowIndexOf(info)
    if not info then return nil end
    for i, one in ipairs(tableInfo or {}) do
        if one == info then return i end
    end
    return nil
end

-- Where a row the measurement left is now, and the row: its very table, wherever lanes have
-- moved it; or, once an undo has put back copies, the row at the place it was measured at,
-- if that still has its title. A row with no title has only the table to go by.
function delayMeasureRowOf(was, row)
    if not was then return nil end
    local at = delayRowIndexOf(was.info)
    if at then return at, tableInfo[at] end
    local info = tableInfo and tableInfo[row]
    if info and was.title ~= nil and was.title ~= "" and info.Title == was.title then return row, info end
    return nil
end

-- One undo step for changes that may or may not come: the table as it was is kept the first
-- time something is about to change, and the table as it is once they are all made.
function delayUndoStep()
    local step = { begun = false }
    function step.change()
        if not step.begun then
            undo_redo.commit({tableInfo, mapping})
            step.begun = true
        end
    end
    function step.finish()
        if step.begun then undo_redo.commit({tableInfo, mapping}) end
    end
    return step
end

-- Lanes made of what was measured: an articulation standing alone, measured as more than one
-- kind or at more than one velocity, given a lane for each delay that differs from the rest
-- by more than the threshold -- see delay_measure's "Lanes from what was measured". By the row
-- the records measured it as. Each entry has:
--   info, title       the articulation's own row, its table, and its title
--   original          its Position and velocity filter before any lane was made
--   low, high         the velocities it took
--   byPosition, byVelocity   whether it may be split either way
--   split             what was chosen: own kinds and velocity splits, see autoSplit
--   lanes, keyOf      the lanes made, in order, and what each takes as "Position|low-high"
--   left, shape       per row table: the delays written into it, and its Position and
--                     velocity filter as they were set, to tell a row changed by hand
--   rows              the rows the split made, as lanesFor said them
--   lost              why it cannot be changed from here any more, once it cannot
-- For this measurement only.
delayMeasureLanes = {}

-- The delays set by hand on the recordings window's graph, cmd- or ctrl-clicked: for each row
-- measured, each kind, and each lane of it -- { [row] = { [kind] = { [key] = ms } } }, a key as
-- lanesFor names it. They stand over what the answers say, at any sensitivity.
delayMeasureByHand = {}

-- What each kind of a measured row answered, velocity by velocity.
function delayLaneAnswers(row)
    local out = {}
    if not (delay_measure and delayMeasureRecords) then return out end
    for _, kind in pairs(delay_measure.kind) do
        local list = delay_measure.answersByVelocity(delayMeasureRecords, row, kind)
        if #list > 0 then out[kind] = list end
    end
    return out
end

-- A key of a row that a lane carries: a column of a lane's own (see features.usesLanes), or
-- the type or second number of one.
local function delayLaneKey(key)
    if type(key) ~= "string" or key == "isLane" then return false end
    if features.usesLanes(key) then return true end
    local base = key:match("^(.-)Type$") or key:match("^(.-)2$")
    return base ~= nil and base ~= "" and features.usesLanes(base)
end

-- A lane made from the articulation's own row: everything a lane has of its own copied, so a
-- note it takes is sent the way the row would send it -- its keyswitches above all.
local function delayNewLane(info)
    local lane = { isLane = true }
    for key, value in pairs(info) do
        if type(value) ~= "table" and delayLaneKey(key) then lane[key] = value end
    end
    return lane
end

-- A row's Position and velocity filter, as one text to compare: what a split set them to.
local function delayLaneShape(info)
    return table.concat({ tostring(info.Position or ""), tostring(info.FilterVelocity or ""),
        tostring(info.FilterVelocityType or ""), tostring(info.FilterVelocity2 or "") }, "|")
end

-- A split put into the table: the articulation's own row given the first row the split makes,
-- and a lane under it for each of the rest -- the lanes there already kept where the split
-- still makes them, so what was typed into one stays.
--
-- `fresh` the first time, as the measurement is taken in: every delay is written, as the
-- measurement writes into every row it measured. After that a row's delay moves only while it
-- says what was written into it. `step` is the undo step it goes into: see delayUndoStep.
-- `claim`, a key as lanesFor names one with the kind it is of -- "legato/all" -- has that
-- row's delay written whatever it says: a delay set by hand on the graph is meant.
--
-- False, and why, where the table is not as the split left it: the row is not its table any
-- more -- an undo puts back copies -- or its lanes, its Position or its velocity filter have
-- been changed by hand. A split is never put over what somebody laid out.
function applyDelayLanes(entry, fresh, step, claim)
    local at = delayRowIndexOf(entry.info)
    if not at then
        entry.lost = "The articulation is not the row it was when it was measured -- an undo puts " ..
            "back copies. Measure it again to change its lanes here."
        return false, entry.lost
    end
    local main = entry.info
    local count = 0
    while tableInfo[at + count + 1] and tableInfo[at + count + 1].isLane do count = count + 1 end
    local changedByHand = count ~= #entry.lanes
    for i = 1, count do
        if tableInfo[at + i] ~= entry.lanes[i] then changedByHand = true end
    end
    if not fresh then
        for _, info in ipairs({ main, table.unpack(entry.lanes) }) do
            if entry.shape[info] and entry.shape[info] ~= delayLaneShape(info) then changedByHand = true end
        end
    end
    if changedByHand then
        entry.lost = "Its lanes, its Position or its velocity filter have been changed by hand since " ..
            "they were made. Measure it again to change its lanes here."
        return false, entry.lost
    end
    entry.lost = nil

    local rows = delay_measure.lanesFor(entry.split, delayLaneAnswers(entry.row),
        entry.original.Position, entry.low, entry.high, delayMeasureByHand[entry.row])

    local function set(info, key, value)
        if info[key] ~= value then
            step.change()
            info[key] = value
        end
    end
    -- The velocities a row takes: the filter the articulation had, where they are all it took,
    -- and Within the band where they are not.
    local function band(info, row)
        if row.low == entry.low and row.high == entry.high then
            set(info, "FilterVelocity", entry.original.FilterVelocity)
            set(info, "FilterVelocityType", entry.original.FilterVelocityType)
            set(info, "FilterVelocity2", entry.original.FilterVelocity2)
        else
            set(info, "FilterVelocity", row.low)
            set(info, "FilterVelocityType", "Within")
            set(info, "FilterVelocity2", row.high)
        end
    end
    local function delay(info, row, made)
        local left = entry.left[info]
        local mine = fresh or made or (claim and claim == row.from .. "/" .. row.key)
            or (left and left[delayMeasureText(info.Delay)])
        if mine and row.ms then set(info, "Delay", tostring(math.floor(row.ms + 0.5))) end
        if mine then
            entry.left[info] = left or {}
            entry.left[info][delayMeasureText(info.Delay)] = true
        end
    end
    local function position(row)
        return row.position ~= "" and row.position or entry.original.Position
    end

    set(main, "Position", position(rows[1]))
    band(main, rows[1])
    delay(main, rows[1], false)

    -- The lanes, the ones there already kept by what they take.
    local keep = {}
    for _, lane in ipairs(entry.lanes) do keep[entry.keyOf[lane]] = lane end
    local lanes, keyOf = {}, {}
    for i = 2, #rows do
        local row = rows[i]
        local key = tostring(row.position) .. "|" .. row.low .. "-" .. row.high
        local lane = keep[key]
        keep[key] = nil
        local made = lane == nil
        if made then lane = delayNewLane(main) end
        set(lane, "Position", position(row))
        band(lane, row)
        delay(lane, row, made)
        lanes[#lanes + 1] = lane
        keyOf[lane] = key
    end

    local same = #lanes == #entry.lanes
    for i = 1, #lanes do
        if lanes[i] ~= entry.lanes[i] then same = false end
    end
    if not same then
        step.change()
        for _ = 1, #entry.lanes do table.remove(tableInfo, at + 1) end
        for i, lane in ipairs(lanes) do table.insert(tableInfo, at + i, lane) end
    end

    -- The columns the rows now need, where the map did not have them.
    local needsPosition, needsVelocity = false, false
    for _, row in ipairs(rows) do
        if row.position ~= "" then needsPosition = true end
        if row.low ~= entry.low or row.high ~= entry.high then needsVelocity = true end
    end
    if needsPosition and not features.columnOn(mapping, "Position") then
        step.change()
        mapping.Position = true
    end
    if needsVelocity and not features.columnOn(mapping, "FilterVelocity") then
        step.change()
        mapping.FilterVelocity = true
    end

    entry.lanes, entry.keyOf, entry.rows = lanes, keyOf, rows
    entry.shape = { [main] = delayLaneShape(main) }
    for _, lane in ipairs(lanes) do entry.shape[lane] = delayLaneShape(lane) end
    return true
end

-- A row measured that can be given lanes, taken in: what it was, and the split the answers
-- call for, put into the table. See applyDelayLanes. Nothing for a row whose velocities are not
-- one stretch to split -- a Fixed filter, or Outside -- unless it can be split by Position.
function makeDelayLanes(row, byPosition, byVelocity, step)
    local info = tableInfo[row]
    if not (info and delay_measure) then return nil end
    local low, high = delay_measure.velocityRange(info)
    if not low then
        if not byPosition then return nil end
        low, high, byVelocity = 1, 127, false
    end
    local entry = {
        row = row, info = info, title = info.Title,
        original = { Position = info.Position, FilterVelocity = info.FilterVelocity,
                     FilterVelocityType = info.FilterVelocityType, FilterVelocity2 = info.FilterVelocity2 },
        low = low, high = high, byPosition = byPosition == true, byVelocity = byVelocity == true,
        lanes = {}, keyOf = {}, left = {}, shape = {},
    }
    local threshold = delay_measure.settings(appSettings.delayMeasure).laneThreshold
    entry.split = delay_measure.autoSplit(delayLaneAnswers(row), threshold, entry.byPosition, entry.byVelocity)
    applyDelayLanes(entry, true, step)
    delayMeasureLanes[row] = entry
    return entry
end

-- A split changed in the recordings window, put into the table as an undo step of its own.
function changeDelayLanes(entry)
    local step = delayUndoStep()
    local ok, why = applyDelayLanes(entry, false, step)
    step.finish()
    return ok, why
end

-- The delay set by hand for a kind of a measured row, at one lane of it.
function delayByHandOf(row, kind, key)
    local kinds = delayMeasureByHand[row]
    local keys = kinds and kinds[kind]
    return keys and tonumber(keys[key or "all"]) or nil
end

-- The last measurement read again at the settings as they are now. Nothing is played: the
-- curves are kept, which is what makes moving the sensitivity worth doing after the fact.
-- With `write`, the delays the measurement left and nobody has changed since are moved to
-- the new answers, as one undo step -- a lane's as well, and a delay set by hand instead of
-- what was read. `claim` is a delay set by hand just now, { row, kind, key }: written whatever
-- the row says, as it was meant.
function rereadDelayMeasurement(write, claim)
    if not (delay_measure and delayMeasureRecords and #delayMeasureRecords > 0) then return end
    local answers = delay_measure.reanswer(delayMeasureRecords, appSettings.delayMeasure)
    delayMeasureAnswers = answers
    if not write then return end
    local step = delayUndoStep()
    for _, one in ipairs(answers) do
        local was = one.primary and not delayMeasureLanes[one.row] and delayMeasureWrote[one.row]
        local _, info = delayMeasureRowOf(was, one.row)
        local ms = delayByHandOf(one.row, one.kind) or one.ms
        local claimed = claim and claim.row == one.row and claim.kind == one.kind
        if was and info and ms and (claimed or was.left[delayMeasureText(info.Delay)]) then
            local value = tostring(math.floor(ms + 0.5))
            if value ~= delayMeasureText(info.Delay) then
                step.change()
                info.Delay = value
            end
            was.info = info
            was.left[value] = true
        end
    end
    for row, entry in pairs(delayMeasureLanes) do
        local claimed = claim and claim.row == row and (claim.kind .. "/" .. (claim.key or "all")) or nil
        applyDelayLanes(entry, false, step, claimed)
    end
    step.finish()
end

-- How sensitive the delay measurement's reading is: in the Delay heading's Sensitivity submenu
-- and in the recordings window, the same four settings in both. Moving one reads the last
-- measurement again as it moves, and once it is let go saves it and moves the delays that
-- measurement left and nobody has changed since.
function delaySensitivityControls(id)
    if not delay_measure then return false end
    appSettings.delayMeasure = appSettings.delayMeasure or {}
    local store = appSettings.delayMeasure
    local set = delay_measure.settings(store)
    local moved, settled = false, false
    local width = math.ceil(appSettings.fontSize / 100 * 150)

    local function slider(key, label, low, high, format, tip, whole)
        reaper.ImGui_SetNextItemWidth(ctx, width)
        local changed, value
        if whole then
            changed, value = reaper.ImGui_SliderInt(ctx, label .. "##delaySensitivity" .. key .. id,
                math.floor(set[key] + 0.5), low, high, format)
        else
            changed, value = reaper.ImGui_SliderDouble(ctx, label .. "##delaySensitivity" .. key .. id,
                set[key], low, high, format)
        end
        if changed then
            store[key] = value
            moved = true
        end
        if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then settled = true end
        setToolTipFunc(tip)
    end

    slider("share", "Attack: share of the rise", 0.01, 0.9, "%.2f",
        "How far up its rise a note's sound has to come to count as\n" ..
        "begun, from whatever was sounding before it to its loudest.\n" ..
        "Smaller is earlier. A tenth is where the harness found the\n" ..
        "start of the sound; half finds the top of a slow swell.")
    slider("repeatShare", "Repeat: share of the parting", 0.05, 0.95, "%.2f",
        "A repeat is read where the note struck again parts from the\n" ..
        "note left alone: how far apart they have to come, as a share\n" ..
        "of the most they ever do. Smaller is earlier.")
    slider("pitchShare", "Legato: share of the move", 0.05, 0.95, "%.2f",
        "A legato transition is read where the sound moves from the\n" ..
        "note before's pitch to its own: how much of the way it has to\n" ..
        "have moved. Smaller is earlier.")
    slider("hold", "Stays past it for", 1, 50, "%d ms",
        "How long it has to stay past that to count, so a click or a\n" ..
        "tail dying away is not read as the note. Larger is later.", true)

    if moved then rereadDelayMeasurement(false) end
    if settled then
        saveAppSettings()
        rereadDelayMeasurement(true)
    end
    return moved or settled
end

-- The four back to their defaults, and the last measurement read again at them: the Delay
-- heading's Sensitivity submenu and the recordings window both have the button.
function resetDelaySensitivity()
    if not delay_measure then return end
    appSettings.delayMeasure = appSettings.delayMeasure or {}
    delay_measure.resetSensitivity(appSettings.delayMeasure)
    saveAppSettings()
    rereadDelayMeasurement(true)
end

-- Called off as the window closes: the track is handed back there and then, there being no
-- next frame to wait for the notes in. See delay_measure.cancel. What the recordings
-- sounded like goes too: the clips are in the temporary folder, and nothing but this window
-- plays them.
function stopDelayMeasurement()
    if not delay_measure then return end
    if delay_measure.running() then delay_measure.cancel("Closed.", true) end
    delay_measure.clearClips()
end

-- The playing the window's keys start: a group's runs one after another -- every one of them,
-- or the one picked -- each from the start of its recording or from where its delay cuts it.
-- nil when nothing they started is playing.
--   group     which group, in the window's list
--   list      the runs, in the order they play, and `at` the one playing
--   fromCut   from where each run's delay cuts it
--   whole     every run of the group, rather than the one picked
--   path      the clip playing, so it is known when it has played out
delayMeasurePlayback = nil

-- Plays the run the playing has got to, or the next after it that has something to play.
local function startDelayPlayback(groups)
    local playback = delayMeasurePlayback
    while playback do
        local group = groups[playback.group]
        local r = playback.list[playback.at]
        local rec = group and r and group.records[r]
        if not rec then
            delayMeasurePlayback = nil
            return
        end
        local last = rec.passes and rec.passes[#rec.passes]
        -- The run playing is the one picked, so the graph and the table follow it.
        delayMeasureRun = r
        local from = playback.fromCut and delayRunCut(group, rec) or 0
        if last and last.clip and delay_measure.playClip(last.clip, from) then
            playback.path = last.clip
            return
        end
        playback.at = playback.at + 1
    end
end

-- A frame of it: the next run once the one playing has played out. Anything else set playing
-- -- a run's button, a click on the graph -- is what is wanted now, and ends it.
local function stepDelayPlayback(groups, playingPath)
    local playback = delayMeasurePlayback
    if not (playback and playback.path) or playingPath == playback.path then return end
    if playingPath ~= nil then
        delayMeasurePlayback = nil
        return
    end
    playback.at, playback.path = playback.at + 1, nil
    startDelayPlayback(groups)
end

-- What space and C do: start the playing asked for, or stop it where it is what is playing.
-- `whole` plays every run of group `g`, and otherwise the run picked.
local function toggleDelayPlayback(groups, g, whole, fromCut)
    local was = delayMeasurePlayback
    local same = was ~= nil and was.group == g and was.whole == whole and was.fromCut == fromCut
        and (whole or was.list[1] == delayMeasureRun)
    delay_measure.stopClip()
    delayMeasurePlayback = nil
    local group = groups[g]
    if same or not group then return end
    local list = {}
    if whole then
        for r = 1, #group.records do list[r] = r end
    else
        list[1] = delayMeasureRun or 1
    end
    delayMeasurePlayback = { group = g, list = list, at = 1, fromCut = fromCut, whole = whole }
    startDelayPlayback(groups)
end

-- Which list the keys walk: the articulations on the left, or the runs of the one picked.
delayMeasureSide = "list"

-- The keys, while the window has them -- and nothing in it is being typed into or dragged, and
-- no modifier is held. Left and right go between the two lists, and up and down walk the one
-- that has them. On the left, space plays every run of the articulation one after another, and
-- C plays each from where its delay cuts it, each again stopping it; enter goes over to the
-- runs, as right does. On the right, space plays the run picked, and C plays it from its cut.
local function delayWindowKeys(groups)
    if (tonumber(reaper.ImGui_GetKeyMods(ctx)) or 0) ~= 0 then return end
    local function pressed(key, again) return reaper.ImGui_IsKeyPressed(ctx, key, again) == true end
    if pressed(reaper.ImGui_Key_LeftArrow(), false) then delayMeasureSide = "list" end
    if pressed(reaper.ImGui_Key_RightArrow(), false) then delayMeasureSide = "runs" end
    local step = (pressed(reaper.ImGui_Key_DownArrow(), true) and 1 or 0)
        - (pressed(reaper.ImGui_Key_UpArrow(), true) and 1 or 0)
    if delayMeasureSide == "runs" then
        local group = groups[delayMeasurePick]
        local count = group and #group.records or 0
        if step ~= 0 and count > 0 then
            delayMeasureRun = math.max(1, math.min(count, (delayMeasureRun or 1) + step))
            delayMeasureScrollTo = "runs"
        end
        if pressed(reaper.ImGui_Key_Space(), false) then toggleDelayPlayback(groups, delayMeasurePick, false, false) end
        if pressed(reaper.ImGui_Key_C(), false) then toggleDelayPlayback(groups, delayMeasurePick, false, true) end
    else
        if step ~= 0 and #groups > 0 then
            local g = math.max(1, math.min(#groups, (delayMeasurePick or 1) + step))
            if g ~= delayMeasurePick then
                -- Another articulation: what was playing is not on the graph any more.
                delay_measure.stopClip()
                delayMeasurePlayback = nil
                delayMeasureRun = 1
                delayMeasurePick = g
            end
            delayMeasureScrollTo = "list"
        end
        if pressed(reaper.ImGui_Key_Space(), false) then toggleDelayPlayback(groups, delayMeasurePick, true, false) end
        if pressed(reaper.ImGui_Key_C(), false) then toggleDelayPlayback(groups, delayMeasurePick, true, true) end
        if pressed(reaper.ImGui_Key_Enter(), false) or pressed(reaper.ImGui_Key_KeypadEnter(), false) then
            delayMeasureSide = "runs"
        end
    end
end

-- A divider that folds what is under it away, as the Creator's own do: white while it shows,
-- grey and saying so while it is folded, and a click on it either way. Whether it shows now.
local function delayFoldLine(name, open)
    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), open and colorWhite or colorGrey)
    reaper.ImGui_SeparatorText(ctx, name .. (open and "" or " [ click to unfold]"))
    if reaper.ImGui_IsItemClicked(ctx) then open = not open end
    reaper.ImGui_PopStyleColor(ctx)
    return open
end

-- The graph's foot, which drags it taller or shorter: a blue line along it and the cursor for
-- it while the mouse is on it or it is dragged, the way ReaFXtive's edges are. No taller than
-- `most`, which leaves the table some room. Kept with the other settings once let go.
local function delayGraphFoot(x, y, width, height, most)
    local grip = math.max(4, math.ceil(appSettings.fontSize / 100 * 6))
    reaper.ImGui_SetCursorScreenPos(ctx, x, y + height)
    reaper.ImGui_InvisibleButton(ctx, "##delayGraphFoot", width, grip)
    local hovered, active = reaper.ImGui_IsItemHovered(ctx), reaper.ImGui_IsItemActive(ctx)
    if active then
        local _, dy = reaper.ImGui_GetMouseDragDelta(ctx, nil, nil, reaper.ImGui_MouseButton_Left(), 0)
        if dy and dy ~= 0 then
            appSettings.delayGraphHeight = math.max(DELAY_GRAPH_LEAST, math.min(most, height + dy))
            reaper.ImGui_ResetMouseDragDelta(ctx, reaper.ImGui_MouseButton_Left())
        end
    end
    if reaper.ImGui_IsItemDeactivated(ctx) then saveAppSettings() end
    if hovered or active then
        reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_ResizeNS())
        reaper.ImGui_DrawList_AddLine(reaper.ImGui_GetWindowDrawList(ctx), x, y + height + 1,
            x + width, y + height + 1, DELAY_ACCENT, 2)
    end
    setToolTipFunc("Drag to make the graph taller or shorter.")
end

-- What each kind is called where its lanes are changed.
local DELAY_KIND_NAMES = { first = "First notes", legato = "Legato", ["repeat"] = "Repeats" }
-- And whose delay a run sent with another kind's is heard with.
local DELAY_KIND_OWNERS = { first = "the first notes'", legato = "the legato's", ["repeat"] = "the repeats'" }

-- The lanes of the picked articulation, and the buttons that change them. Only for one that
-- was given lanes -- standing alone, filtering on nothing but its velocities: a legato lane and
-- a repeat lane, each where it was measured; and each kind with a row of its own split on
-- velocity where it was measured at more than one, at points that can be moved, added and
-- taken away. Under them, the rows it all makes, each with the delay it is sent with. Each
-- change goes into the table there and then, an undo step of its own.
local function drawDelayLanes(group)
    local entry = delayMeasureLanes[group.row]
    if not entry then
        if group.records[1] and group.records[1].forcesFirst then
            reaper.ImGui_TextDisabled(ctx, "Lanes: none made here. A First row with no lanes makes every " ..
                "note the first of a phrase, and lanes under it would undo that.")
        else
            reaper.ImGui_TextDisabled(ctx, "Lanes: none made here. This articulation has lanes or filters " ..
                "of its own, and is measured as it is laid out.")
        end
        return
    end
    reaper.ImGui_SeparatorText(ctx, "Lanes")
    if entry.lost then
        reaper.ImGui_PushTextWrapPos(ctx, 0)
        reaper.ImGui_TextColored(ctx, DELAY_WRONG, entry.lost)
        reaper.ImGui_PopTextWrapPos(ctx)
        return
    end
    local kind, split, position = delay_measure.kind, entry.split, entry.original.Position
    local answers = delayLaneAnswers(group.row)
    local threshold = delay_measure.settings(appSettings.delayMeasure).laneThreshold
    local changed = false

    if entry.byPosition then
        local repeatOwn = split.own[kind.repeated] == true
        reaper.ImGui_BeginDisabled(ctx, answers[kind.legato] == nil or repeatOwn)
        local retLegato, legatoOn = reaper.ImGui_Checkbox(ctx, "Legato lane##delayLaneLegato",
            split.own[kind.legato] == true or repeatOwn)
        if retLegato then
            split.own[kind.legato] = legatoOn or nil
            changed = true
        end
        reaper.ImGui_EndDisabled(ctx)
        setToolTipFunc(answers[kind.legato] == nil
            and "Measure first+legato to give the legato a lane of its own."
            or "Legato notes in a lane of their own, sent with the legato's\n" ..
               "delay. The articulation's own row takes the first notes, and\n" ..
               "the repeats where they have no lane of their own.")
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_BeginDisabled(ctx, answers[kind.repeated] == nil)
        local retRepeat, repeatOn = reaper.ImGui_Checkbox(ctx, "Repeat lane##delayLaneRepeat", repeatOwn)
        if retRepeat then
            split.own[kind.repeated] = repeatOn or nil
            -- No Position takes first notes and legato ones together, so with the repeats
            -- taken out, the legato notes need a lane too.
            if repeatOn then split.own[kind.legato] = true end
            changed = true
        end
        reaper.ImGui_EndDisabled(ctx)
        setToolTipFunc(answers[kind.repeated] == nil
            and "Measure first+repeat+legato to give the repeats a lane of their own."
            or "A note struck again on the same pitch in a lane of its own,\n" ..
               "sent with the repeat's delay. It takes the legato notes into\n" ..
               "a lane of their own as well.")
    end

    if entry.byVelocity then
        for _, k in ipairs({ kind.first, kind.legato, kind.repeated }) do
            local list = answers[k]
            if list and delay_measure.ownRow(split, position, k) then
                local name = DELAY_KIND_NAMES[k] or k
                if #list < 2 then
                    reaper.ImGui_TextDisabled(ctx, name .. ": measured at one velocity. More velocities " ..
                        "in the settings can split it.")
                else
                    local points = split.points[k]
                    local on = points ~= nil and #points > 0
                    local retSplit, splitOn = reaper.ImGui_Checkbox(ctx, name .. ": split on velocity##delaySplit" .. k, on)
                    if retSplit then
                        if splitOn then
                            local auto = delay_measure.splitPoints(list, threshold)
                            split.points[k] = #auto > 0 and auto or delay_measure.firstSplit(list)
                        else
                            split.points[k] = nil
                        end
                        changed = true
                    end
                    setToolTipFunc("A lane for each band of velocities, each sent with the delay\n" ..
                        "its velocities answered. A split is the softest velocity of\n" ..
                        "the band above it.")
                    if on then
                        for i, point in ipairs(points) do
                            reaper.ImGui_SameLine(ctx)
                            reaper.ImGui_SetNextItemWidth(ctx, math.ceil(appSettings.fontSize / 100 * 110))
                            local moved, value = reaper.ImGui_SliderInt(ctx, "##delaySplitAt" .. k .. i, point,
                                entry.low + 1, entry.high, "at %d")
                            if moved then points[i] = value end
                            -- Into the table once let go, not at every step of the drag.
                            if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then changed = true end
                            setToolTipFunc("Where the split is: the softest velocity of the band above it.")
                            reaper.ImGui_SameLine(ctx)
                            if reaper.ImGui_SmallButton(ctx, "x##delaySplitRemove" .. k .. i) then
                                table.remove(points, i)
                                if #points == 0 then split.points[k] = nil end
                                changed = true
                                break
                            end
                            setToolTipFunc("Take this split away.")
                        end
                        -- Another split, in the middle of the widest band, while one can be.
                        local widest
                        for _, band in ipairs(delay_measure.bandsFor(points, entry.low, entry.high)) do
                            if band.high > band.low and (not widest or band.high - band.low > widest.high - widest.low) then
                                widest = band
                            end
                        end
                        if widest then
                            reaper.ImGui_SameLine(ctx)
                            if reaper.ImGui_SmallButton(ctx, "+##delaySplitAdd" .. k) then
                                points[#points + 1] = (widest.low + widest.high) // 2 + 1
                                changed = true
                            end
                            setToolTipFunc("Another split, in the middle of the widest band.")
                        end
                    end
                end
            end
        end
    end

    if changed then
        -- Each kind's splits in order, once each.
        for k, points in pairs(split.points) do
            table.sort(points)
            local kept = {}
            for _, point in ipairs(points) do
                if point > entry.low and point <= entry.high and point ~= kept[#kept] then kept[#kept + 1] = point end
            end
            split.points[k] = #kept > 0 and kept or nil
        end
        changeDelayLanes(entry)
        if entry.lost then return end
    end

    -- What it all makes, in the order the script tries the rows.
    local rows = delay_measure.lanesFor(split, answers, position, entry.low, entry.high,
        delayMeasureByHand[group.row])
    local parts = {}
    for _, row in ipairs(rows) do
        parts[#parts + 1] = delay_measure.laneName(row, entry.low, entry.high) .. ": " ..
            (row.ms and string.format("%.0f ms", row.ms) or "no answer") .. (row.byHand and " by hand" or "")
    end
    reaper.ImGui_TextDisabled(ctx, (#rows > 1 and "Rows:  " or "One row:  ") .. table.concat(parts, "   "))
    setToolTipFunc(string.format("The articulation's own row first, then its lanes, as the script\n" ..
        "tries them. Made where two delays differ by more than %d ms,\n" ..
        "which the settings change.", threshold))
end

-- Whether the window has the keys: read by the Creator's own window, a frame behind, so the
-- arrows, enter and escape pressed here do not also walk the table.
delayWindowHasKeys = false

function drawDelayMeasureWindow()
    delayWindowHasKeys = false
    if not (delayMeasureWindowOpen and delay_measure and delayMeasureRecords) then return end
    reaper.ImGui_SetNextWindowSize(ctx, 960, 640, reaper.ImGui_Cond_FirstUseEver())
    local visible, open = reaper.ImGui_Begin(ctx, "Delay measurement##delayMeasureRecordings", true)
    if visible then
        local groups = delayRecordGroups(delayMeasureRecords)
        delayMeasurePick = math.max(1, math.min(delayMeasurePick or 1, math.max(#groups, 1)))

        local hasKeys = reaper.ImGui_IsWindowFocused(ctx, reaper.ImGui_FocusedFlags_RootAndChildWindows()) == true
            and not reaper.ImGui_IsAnyItemActive(ctx)
        delayWindowHasKeys = hasKeys
        if hasKeys then delayWindowKeys(groups) end
        stepDelayPlayback(groups, (delay_measure.clipPlaying()))
        local playingPath, playingAt = delay_measure.clipPlaying()

        if delayMeasureSaid then reaper.ImGui_TextDisabled(ctx, tostring(delayMeasureSaid)) end

        -- The sensitivity, here where its effect can be seen: moving it moves the answers
        -- drawn below, and once let go, the delays the measurement left in the table. Folded
        -- away until it is wanted.
        delaySensitivityOpen = delayFoldLine("Sensitivity", delaySensitivityOpen == true)
        if delaySensitivityOpen then
            delaySensitivityControls("Window")
            if reaper.ImGui_Button(ctx, "Reset sensitivity##delayWindowResetSensitivity") then
                resetDelaySensitivity()
            end
            setToolTipFunc("The four back to their defaults, and the recordings read\n" ..
                "again at them.")
            reaper.ImGui_SameLine(ctx)
            reaper.ImGui_TextDisabled(ctx, "Moving these reads the recordings again. The delays " ..
                "this measurement wrote follow, unless they have been changed since.")
        end
        reaper.ImGui_Separator(ctx)

        -- Which articulation, on the left; every run it was measured in, on the right. The list
        -- the keys walk is edged in the accent: the colour held around the whole child, popped
        -- after its end, as the converter edges the table that has the keys.
        local listWidth = math.ceil(appSettings.fontSize / 100 * 260)
        local _, availableHeight = reaper.ImGui_GetContentRegionAvail(ctx)
        local listHasKeys = hasKeys and delayMeasureSide ~= "runs"
        if listHasKeys then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Border(), DELAY_ACCENT) end
        if reaper.ImGui_BeginChild(ctx, "delayRecordList", listWidth, availableHeight,
            reaper.ImGui_ChildFlags_Borders()) then
            for g, group in ipairs(groups) do
                local label, said = delayGroupLabel(g, group)
                if not said then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), DELAY_WRONG) end
                if reaper.ImGui_Selectable(ctx, label .. "  --  " .. (said or "no answer") ..
                    "##delayRecord" .. g, g == delayMeasurePick) then
                    -- Another articulation picked: what was playing is not on the graph any
                    -- more, and its first run is the one picked.
                    if g ~= delayMeasurePick then
                        delay_measure.stopClip()
                        delayMeasurePlayback = nil
                        delayMeasureRun = 1
                    end
                    delayMeasurePick = g
                    delayMeasureSide = "list"
                end
                if not said then reaper.ImGui_PopStyleColor(ctx) end
                if g == delayMeasurePick and delayMeasureScrollTo == "list" then
                    reaper.ImGui_SetScrollHereY(ctx, 0.5)
                    delayMeasureScrollTo = nil
                end
            end
            reaper.ImGui_EndChild(ctx)
        end
        if listHasKeys then reaper.ImGui_PopStyleColor(ctx) end

        -- The right side does not scroll: the table at its foot does, and the graph stays put.
        reaper.ImGui_SameLine(ctx)
        if reaper.ImGui_BeginChild(ctx, "delayRecordView", 0, availableHeight, 0,
            reaper.ImGui_WindowFlags_NoScrollbar() | reaper.ImGui_WindowFlags_NoScrollWithMouse()) then
            local group = groups[delayMeasurePick]
            if group then
                delayMeasureRun = math.max(1, math.min(delayMeasureRun or 1, #group.records))
                local picked = group.records[delayMeasureRun]

                -- What the articulation answered, all its runs together; and what the picked
                -- run's lane is sent with, where that was set by hand. Then the run picked, in
                -- its colour.
                local average, count, low, high = delayGroupAverage(group)
                local laneMs, laneByHand, _, _, laneFrom = delayLaneDelayFor(group, picked)
                local bits = { tostring(group.title), tostring(group.kind) }
                if average then
                    bits[#bits + 1] = string.format("average %.0f ms of %d", average, count)
                    if count > 1 then bits[#bits + 1] = string.format("(%.0f to %.0f)", low, high) end
                else
                    bits[#bits + 1] = "no answer"
                end
                if laneMs and laneFrom ~= group.kind then
                    -- Its notes go to another kind's row, and are heard with that delay.
                    bits[#bits + 1] = string.format("sent with %s delay, %.0f ms%s",
                        DELAY_KIND_OWNERS[laneFrom] or tostring(laneFrom), laneMs, laneByHand and " by hand" or "")
                elseif laneByHand then
                    bits[#bits + 1] = string.format("set by hand %.0f ms", laneMs)
                end
                reaper.ImGui_Text(ctx, table.concat(bits, "   "))
                local runBits = { "Run " .. delayMeasureRun .. ": " .. delayRunLabel(picked) }
                if picked.speed then runBits[#runBits + 1] = picked.speed .. " ms since the note before, to the script" end
                if picked.expect then runBits[#runBits + 1] = "the row sends velocity " .. picked.expect end
                reaper.ImGui_TextColored(ctx, delayRunColour(delayMeasureRun), table.concat(runBits, "   "))

                drawDelayLanes(group)

                -- The runs on one graph, as tall as it was dragged to, and where what is
                -- playing has got to.
                local width, room = reaper.ImGui_GetContentRegionAvail(ctx)
                width = math.max(200, width or 200)
                local line = reaper.ImGui_GetTextLineHeightWithSpacing(ctx) or 17
                -- Under the graph: its foot, three lines of what it shows, and a table of four.
                local most = math.max(DELAY_GRAPH_LEAST, (room or 0) - line * 8)
                local graphHeight = math.max(DELAY_GRAPH_LEAST,
                    math.min(most, tonumber(appSettings.delayGraphHeight) or DELAY_GRAPH_START))
                local gx, gy = reaper.ImGui_GetCursorScreenPos(ctx)
                drawDelayGroupGraph(group, delayMeasureRun, width, graphHeight, playingPath, playingAt)
                delayGraphFoot(gx, gy, width, graphHeight, most)
                reaper.ImGui_TextDisabled(ctx, "colours: each run, the picked one brightest   faint: a repeat's " ..
                    "note alone   grey: into the script   white: to the instrument   pitch colours: each note's " ..
                    "harmonics   green: the delay it is sent with   yellow: playing")
                reaper.ImGui_TextDisabled(ctx, "Click the top half to play the picked run from there; the bottom " ..
                    "half to put its point there by hand, right-click to take it away; " .. delayCommandKeyName() ..
                    "-click the bottom half to set the delay itself. Keys: arrows, space, C, enter.")
                if not delay_measure.canPlay() then
                    reaper.ImGui_TextDisabled(ctx, "Listening back needs the SWS extension.")
                end

                -- The runs, in the rest of the height, scrolling on their own. Edged in the
                -- accent while the keys walk them.
                local _, rest = reaper.ImGui_GetContentRegionAvail(ctx)
                rest = math.max(line * 4, rest or 0)
                local tx, ty = reaper.ImGui_GetCursorScreenPos(ctx)
                drawDelayGroupTable(group, playingPath, rest)
                if hasKeys and delayMeasureSide == "runs" then
                    reaper.ImGui_DrawList_AddRect(reaper.ImGui_GetWindowDrawList(ctx), tx, ty, tx + width,
                        ty + rest, DELAY_ACCENT)
                end
            end
            reaper.ImGui_EndChild(ctx)
        end
        reaper.ImGui_End(ctx)
    end
    if not open then
        delayMeasureWindowOpen = false
        delayWindowHasKeys = false
        -- Nothing plays on behind a window that is gone.
        delayMeasurePlayback = nil
        delay_measure.stopClip()
    end
end

-- What went wrong, once a measurement could not start or was stopped by it rather than by
-- hand -- an articulation that could not be selected, a probe that never answered, a row that
-- could not be read: put up over the window, as a reason left in a menu that has closed is
-- one nobody reads. The recordings a button away, where there are some to look at. Opened
-- once for each thing said; OK, enter or escape puts it away.
local function drawDelayMeasureNotice()
    local name = "Delay measurement##delayMeasureNotice"
    local notice = delayMeasureNotice
    if notice and not notice.shown then
        reaper.ImGui_OpenPopup(ctx, name)
        notice.shown = true
    end
    local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
    reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
    if not reaper.ImGui_BeginPopupModal(ctx, name, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
        return
    end
    if not notice then
        reaper.ImGui_CloseCurrentPopup(ctx)
        reaper.ImGui_EndPopup(ctx)
        return
    end
    reaper.ImGui_PushTextWrapPos(ctx, math.ceil(appSettings.fontSize / 100 * 420))
    reaper.ImGui_Text(ctx, tostring(notice.text))
    reaper.ImGui_PopTextWrapPos(ctx)
    local done = false
    if notice.records then
        if reaper.ImGui_Button(ctx, "Show recordings and adjust capture") then
            delayMeasureWindowOpen = true
            done = true
        end
        setToolTipFunc("What the measurement played and heard, drawn, with where\n" ..
            "each answer was read -- or why it could not be.")
        reaper.ImGui_SameLine(ctx)
    end
    if reaper.ImGui_Button(ctx, "OK", 120, 0) or escape
       or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter()) then
        done = true
    end
    if done then
        delayMeasureNotice = nil
        reaper.ImGui_CloseCurrentPopup(ctx)
    end
    reaper.ImGui_EndPopup(ctx)
end

-- The measurement in hand, in a popup over the window while it runs: how far it has got,
-- about how long is left, and a button that stops it -- escape too. Modal, as the track is
-- borrowed and the table is written to when it is done. Opened every frame it runs and
-- closed the first frame it does not, the way the video editor's progress popups are.
-- Drawn from the main window, so its name means the same where it is opened as where it is
-- begun. Once it is not running, what went wrong, if anything did.
function drawDelayMeasureProgress()
    if not delay_measure then return end
    local name = "Measuring delays##delayMeasureProgress"
    local running = delay_measure.running()
    if running then reaper.ImGui_OpenPopup(ctx, name) end
    if not running then drawDelayMeasureNotice() end

    -- In the middle of the window when it comes up.
    local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
    reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
    if not reaper.ImGui_BeginPopupModal(ctx, name, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
        return
    end
    if not running then
        reaper.ImGui_CloseCurrentPopup(ctx)
        reaper.ImGui_EndPopup(ctx)
        return
    end

    local state = delay_measure.state() or {}
    local of = math.max(1, state.of or 1)
    -- Offline, an articulation is rendered rather than played: REAPER's own render window
    -- comes up over this while it is.
    reaper.ImGui_Text(ctx, string.format("%s %d of %d%s", state.offline and "Rendering" or "Measuring",
        math.min(state.at or 1, of), of, state.title and (" -- " .. tostring(state.title)) or ""))
    local fraction = math.max(0, math.min(1, state.fraction or 0))
    reaper.ImGui_ProgressBar(ctx, fraction, 300, 0, string.format("%d%%", math.floor(fraction * 100)))

    -- Minutes and seconds, to the second.
    local function clock(seconds)
        seconds = math.max(0, math.floor((tonumber(seconds) or 0) + 0.5))
        return string.format("%d:%02d", seconds // 60, seconds % 60)
    end
    if state.stopping then
        reaper.ImGui_TextDisabled(ctx, "Stopping: letting the notes go...")
    else
        reaper.ImGui_Text(ctx, "About " .. clock(state.left) .. " left")
    end
    if state.listening then
        reaper.ImGui_TextDisabled(ctx, "Reading the phrase at its notes' harmonics...")
    end

    -- Asked once: stopping takes the moment the notes need to be let go in.
    reaper.ImGui_BeginDisabled(ctx, state.stopping == true)
    if reaper.ImGui_Button(ctx, "Cancel", 120, 0) or (escape and not state.stopping) then
        delay_measure.cancel("Stopped.")
    end
    reaper.ImGui_EndDisabled(ctx)
    setToolTipFunc("Stop measuring (escape). Nothing is written into the Delay\n" ..
        "column, and what was recorded so far can still be looked at.")
    reaper.ImGui_EndPopup(ctx)
end

--------------------------------------------------------------------------------
-- Playing every articulation
--------------------------------------------------------------------------------
-- Each articulation in turn, the way its play button plays it: what the row sends, then the
-- note, let go after a second by the timer that lets every played articulation go -- and a
-- moment's quiet before the next. From the top of the table to the bottom, until the last or
-- until the popup it puts up stops it. See drawPlayAllProgress.
local PLAY_ALL_GAP = 0.4

function startPlayAll()
    if not tableInfo or #tableInfo == 0 then return end
    playAllState = { at = 0, of = #tableInfo, nextAt = reaper.time_precise() }
end

-- Whatever articulation is sounding, let go now rather than at the end of its second, and
-- the script the playing went round put back -- at once where there is no next frame to do it
-- in. The two helpers are the table's, and exist once it has been drawn: before that, nothing
-- has been played.
function releaseAudition(immediately)
    if playingArticulationId and type(findChannelOffset) == "function" then
        reaper.StuffMIDIMessage(0, 0x80 + findChannelOffset(playingArticulationId),
            findNoteToPlay(playingArticulationId), 64)
        playingArticulationId = nil
        playingArticulationTime = nil
        mouseOrKeyHasTriggeredArticulation = nil
        unbypassAnyArticulationMapTime = reaper.time_precise()
    end
    if immediately and anyArticulationScriptOnSelectedTrackHasBeenBypassed
       and type(bypassAnyArticulationScriptOnSelectedTracks) == "function" then
        bypassAnyArticulationScriptOnSelectedTracks(false)
        unbypassAnyArticulationMapTime = nil
    end
end

function stopPlayAll(immediately)
    if not playAllState then return end
    playAllState = nil
    releaseAudition(immediately)
end

-- A frame of it: the next articulation once the one before has been let go and the quiet
-- after it is over. Played as a click plays it but let go by the timer, as a click held for
-- no time at all would be.
function stepPlayAll()
    local state = playAllState
    if not state then return end
    local now = reaper.time_precise()
    if playingArticulationId then
        state.nextAt = now + PLAY_ALL_GAP
        return
    end
    if now < state.nextAt then return end
    state.at = state.at + 1
    if state.at > state.of or not tableInfo[state.at] then
        playAllState = nil
        return
    end
    sendArticulation(state.at, nil)
end

-- Play all, in a popup over the window while it goes: which articulation is playing, how far
-- down the table it has got, and a Stop -- escape too. Modal, as a play button pressed under it
-- would play over it. Opened every frame it plays and closed the first frame it does not, as
-- the measuring popup is.
function drawPlayAllProgress()
    local name = "Playing all##playAllProgress"
    local playing = playAllState ~= nil
    if playing then reaper.ImGui_OpenPopup(ctx, name) end
    local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
    reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
    if not reaper.ImGui_BeginPopupModal(ctx, name, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
        return
    end
    if not playing then
        reaper.ImGui_CloseCurrentPopup(ctx)
        reaper.ImGui_EndPopup(ctx)
        return
    end
    local state = playAllState
    local at = math.max(1, math.min(state.at, state.of))
    local title = tableInfo[at] and tableInfo[at].Title
    title = (title and title ~= "") and (" -- " .. tostring(title)) or ""
    reaper.ImGui_Text(ctx, string.format("Playing %d of %d%s", at, state.of, title))
    local fraction = math.max(0, math.min(1, state.at / math.max(1, state.of)))
    reaper.ImGui_ProgressBar(ctx, fraction, 300, 0, string.format("%d%%", math.floor(fraction * 100)))
    if reaper.ImGui_Button(ctx, "Stop", 120, 0) or escape then
        stopPlayAll()
    end
    setToolTipFunc("Stop playing (escape). What is sounding is let go at once.")
    reaper.ImGui_EndPopup(ctx)
end

-- The play column's heading: what an articulation is played with when its play button is
-- pressed -- the note, moved into the range of a row whose pitch filter is a Minimum, a
-- Maximum or a Within (see findNoteToPlay), and how hard -- and every articulation played in
-- turn. The same two settings as Audition Note and Audition Velocity in the settings, nearer
-- to where they are used.
function playColumnMenu()
    if not reaper.ImGui_BeginPopup(ctx, "playColumnMenu") then return end
    local changed = false
    -- With a background behind each slider, which a popup does not paint by itself.
    if pushPopupFieldColors then pushPopupFieldColors() end
    local note = math.floor(tonumber(appSettings.auditionNote) or 64)
    reaper.ImGui_SetNextItemWidth(ctx, 160)
    local retNote, newNote = reaper.ImGui_SliderInt(ctx, "Note##playColumnNote", note, 0, 127,
        tostring(allNoteValuesMap[note] or note))
    if retNote then appSettings.auditionNote = newNote; changed = true end
    setToolTipFunc("The note an articulation is played with. A row with a Minimum,\n" ..
        "Maximum or Within pitch filter is played at the nearest note it takes.")
    local velocity = math.floor(tonumber(appSettings.auditionVelocity) or 100)
    reaper.ImGui_SetNextItemWidth(ctx, 160)
    local retVelocity, newVelocity = reaper.ImGui_SliderInt(ctx, "Velocity##playColumnVelocity",
        math.max(1, velocity), 1, 127)
    if retVelocity then appSettings.auditionVelocity = newVelocity; changed = true end
    setToolTipFunc("How hard it is played.")
    if popPopupFieldColors then popPopupFieldColors() end
    if changed then saveAppSettings() end

    reaper.ImGui_Separator(ctx)
    reaper.ImGui_BeginDisabled(ctx, not tableInfo or #tableInfo == 0)
    if reaper.ImGui_Selectable(ctx, "Play all##playColumnPlayAll") then
        startPlayAll()
        reaper.ImGui_CloseCurrentPopup(ctx)
    end
    reaper.ImGui_EndDisabled(ctx)
    setToolTipFunc("Plays every articulation in turn, from the top of the table to\n" ..
        "the bottom, the way its play button does. A window says which\n" ..
        "is playing, and stops it.")
    if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
    reaper.ImGui_EndPopup(ctx)
end


local function loop()
    -- Which frame this is. Nothing is counted from it; it is only how something worked out
    -- once a frame knows it is looking at the same frame again.
    creatorFrame = (creatorFrame or 0) + 1
    -- The row of buttons along the bottom is on one line, so the window can never be
    -- narrower than that row; bottomRowWidth is measured as it is drawn.
    -- 700 whatever the font is set to: the mappings, filters and extras are four rows of
    -- buttons side by side, and below that they wrap and the panel stops making sense.
    -- The scaled figure is what a larger font needs on top of that.
    local minimumsWidth = math.max(700, math.ceil(appSettings.fontSize/100 * 704),
                                   bottomRowWidth or 0)
    reaper.ImGui_SetNextWindowBgAlpha(ctx, 1) -- Transparent background
    
    modern_ui.apply(ctx)
    --modern_ui.ApplyReaperThemeToImGui()
    
    -- A measurement in hand, moved along one frame.
    --
    -- It is a sequence in time rather than a function that answers: the probe plays by sample
    -- count and says when it has heard something, so this is stepped from here and the
    -- answers are collected when it is finished. See delay_measure.
    if delay_measure and delay_measure.running() then
        delay_measure.step()
    elseif delay_measure then
        local answers, said, records, trouble = delay_measure.take()
        if answers then
            local step = delayUndoStep()
            delayMeasureWrote = {}
            delayMeasureLanes = {}
            delayMeasureByHand = {}
            delayMeasureRecords = records
            -- The rows that can be given lanes: an articulation standing alone, filtering on
            -- nothing but its velocities. Their delays are the lanes' -- see makeDelayLanes.
            local laneRows = {}
            for _, rec in ipairs(records or {}) do
                local info = tableInfo[rec.row]
                if (rec.lanesByPosition or rec.lanesByVelocity) and info and not info.isLane
                   and not laneRows[rec.row] then
                    laneRows[rec.row] = { byPosition = rec.lanesByPosition, byVelocity = rec.lanesByVelocity }
                end
            end
            for _, one in ipairs(answers) do
                -- A row's Delay is one number, and it is the one for the kind its Position
                -- names first: a legato row's transition, a first note's attack, a repeated
                -- row's repeat. Anything else measured for it is in the recordings rather
                -- than written.
                local own = one.primary and tableInfo[one.row] and not laneRows[one.row]
                if own and one.ms then
                    step.change()
                    tableInfo[one.row].Delay = tostring(math.floor(one.ms + 0.5))
                end
                -- What each row measured was left saying, answered or not: a row that could
                -- not be read at this sensitivity may be at another, and is filled in then
                -- if nobody has given it a delay in the meantime.
                if own then
                    delayMeasureWrote[one.row] = delayMeasureLeft(tableInfo[one.row])
                end
            end
            -- From the bottom up: a lane put in moves the rows under it, which are done by then.
            local laneOrder = {}
            for row in pairs(laneRows) do laneOrder[#laneOrder + 1] = row end
            table.sort(laneOrder, function(a, b) return a > b end)
            for _, row in ipairs(laneOrder) do
                makeDelayLanes(row, laneRows[row].byPosition, laneRows[row].byVelocity, step)
            end
            step.finish()
            delayMeasureSaid = said
            delayMeasureAnswers = answers
            delayMeasurePick = 1
            delayMeasureRun = 1
            delayMeasurePlayback = nil
            -- Something that went wrong is put in front of whoever started it: an articulation
            -- that could not be selected, a probe that never answered, a row not read. Not a
            -- run stopped by hand, which says nothing they do not know.
            if trouble then
                delayMeasureNotice = { text = tostring(said or "Something went wrong."),
                                       records = records ~= nil and #records > 0 }
            end
            -- What was heard is put up when debug mode asks for it.
            if appSettings.delayMeasure and appSettings.delayMeasure.debug then
                delayMeasureWindowOpen = true
            end
        end
    end

    reaper.SetExtState("articulationMap", "currentMapName", mapName and mapName or "", false)

    -- Which script this window is editing, for the List Overview to read.
    --
    -- Written every frame, and written as nothing when no map is open. It used to be set
    -- only while a map WAS open, which meant that after closing one the last path stayed
    -- behind: the List Overview went on offering "Save script and update" for a script
    -- this window no longer had, and clicking it asked for a save of nothing.
    reaper.SetExtState("articulationMap", "scriptThatIsOpen",
        (mapName and mapName ~= "")
            and (reaper.GetResourcePath() .. "/Effects/Articulation Scripts/" .. mapName .. ".jsfx")
            or "", false)
    -- A script handed over by the List Overview, to edit or to start.
    --
    -- Nothing is touched before the script is opened. It used to empty the table and name
    -- the map after the track first, whichever of the two this was -- and that named map
    -- with nothing in it is a map with unsaved changes, so the question "edit this
    -- script?" answered itself with a popup and the script was never read. What was left
    -- on screen was an empty map named after the track: a new script, which is not what
    -- "Click to edit script" was clicked for. resetCreator marks a map saved as the
    -- Creator starts, so this was so even on the very first frame of a fresh window.
    openPath = reaper.GetExtState("articulationMap", "openScript")
    if openPath and openPath ~= "" then 
        reaper.DeleteExtState("articulationMap", "openScript", true)        
        if openPath:sub(1, 7) == "[EMPTY]" then
            -- "Create new script": an empty map, named after the track it is for.
            tableInfo = {}
            -- The name the List Overview sent with it, which is the track it was showing.
            -- Only asked for here when nothing came with it, because the selected track is
            -- not always that one: a MIDI editor open on an item from elsewhere is enough
            -- for the two to differ, and the map would come out named after the wrong one.
            local sent = openPath:match("^%[EMPTY%]\t(.+)$")
            if sent then
                mapName = sent
            else
                local track = reaper.GetSelectedTrack(0, 0)
                if track then
                    local named, trackName = reaper.GetTrackName(track)
                    if named then mapName = trackName end
                end
            end
        else
            -- Everything the map holds comes out of the file, name and all, and a read
            -- that fails leaves what was here rather than emptying it.
            editFirstSelected(openPath)
        end
    end

    openJson = reaper.GetExtState("articulationMap", "openJson")
    if openJson and openJson ~= "" then 
        reaper.DeleteExtState("articulationMap", "openJson", true)        
        importArticulationSet(true, openJson)
        -- A map handed over by the browser is the map as it is on disk, so there is
        -- nothing to lose yet. Without this the next New or Close would say otherwise.
        markMapSaved()
    end

    -- A layer IS its name, and its number is where that name appears counting from the
    -- top, so the number is worked out here rather than typed: adding a row, deleting
    -- one, or naming a layer all change it at once. Two layers answering to one name are
    -- made one here as well, which is what keeps a map that came off the disk with the
    -- same name on two layers from reading as one thing in two colours.
    --
    -- After the first pass there is nothing to move and this does nothing, so it costs
    -- one walk of the rows.
    layerInfo = dynamic_layers.renumber(tableInfo, layerInfo)

    saveScript = reaper.GetExtState("articulationMap", "saveScript")
    if saveScript and saveScript ~= "" then 
        reaper.DeleteExtState("articulationMap", "saveScript", true)
        -- Only if there is a map to save. The List Overview asks for this when it thinks
        -- this window holds the script it is looking at, and if it is wrong about that
        -- the answer is to do nothing and say so, not to generate from an empty table.
        if mapName and mapName ~= "" then
            addmapToSelectedTracks()
            closeApp()
        else
            popupOkTitle = "Nothing to save"
            popupOkDescription = "No map is open in the Script Creator, so there is\n" ..
                "nothing to save and send to the track."
            reaper.ImGui_OpenPopup(ctx, popupOkTitle)
        end
    end
    
    if windowW and windowH and minimumsWidth and not mouseDown then
        local set = false
        local min_tableHeight = math.ceil(appSettings.fontSize / 100 * 130)
        --[[ 
        if appSettings.autoResizeWindowHeight then
            if tableEndPosY and tableHeight and math.abs(tableHeight - tableEndPosY) > min_tableHeight then
                set = true 
                windowH = windowH - (tableHeight - tableEndPosY)  + 8
            end
        else 
        end
         ]]
        if not hideTableButtons and tableHeight and tableHeight < min_tableHeight then 
            set = true
            windowH = windowH + (min_tableHeight - tableHeight)
        end
        
        if windowH and windowH < minimumsWidth then 
            set = true
            windowH = minimumsWidth
        end
        
        
        if appSettings.autoResizeWindowWidth then 
            if tableWidth and tableWidth > minimumsWidth then
                set = true 
                windowW = tableWidth+16+4
            elseif windowW < minimumsWidth + 8 then
                set = true 
                windowW = minimumsWidth + 8
            end
        else
            if windowW < minimumsWidth + 8 then
                set = true 
                windowW = minimumsWidth + 8
            end
        end
        
        if set then
            reaper.ImGui_SetNextWindowSize(ctx, windowW, windowH +8) 
        end 
    end

    --reaper.ImGui_SetNextWindowSize(ctx, minimumsWidth + 8, minimumsWidth*1.5, reaper.ImGui_Cond_FirstUseEver())
    local visible, open = reaper.ImGui_Begin(ctx, 'Articulation Creator', true,
    -- reaper.ImGui_WindowFlags_NoDecoration() |
                                             reaper.ImGui_WindowFlags_TopMost() -- | reaper.ImGui_WindowFlags_NoMove()
    -- | reaper.ImGui_WindowFlags_NoBackground()
    -- | reaper.ImGui_FocusedFlags_None()
    | reaper.ImGui_WindowFlags_NoDocking()
    | reaper.ImGui_WindowFlags_NoTitleBar() -- | reaper.ImGui_WindowFlags_AlwaysAutoResize()
    --| reaper.ImGui_WindowFlags_MenuBar()
    )
    
    
    
    if visible then
        reaper.ImGui_BeginChild(ctx, "entireApp")
        ctrl = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Super())
        cmd = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Ctrl())
        alt = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Alt())
        shift = reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Mod_Shift())
        -- The delay measurement's window has keys of its own while it has the focus -- the
        -- arrows walk its lists and enter goes between them -- and the table must not answer
        -- them as well. A frame behind, as it is drawn after this window.
        local keysAreTheDelayWindows = delayWindowHasKeys == true
        enterDown = not keysAreTheDelayWindows and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_Enter())
        enter = not keysAreTheDelayWindows and reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_Enter())
        escape = not keysAreTheDelayWindows and reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_Escape())
        mouseDown = reaper.ImGui_IsMouseClicked(ctx, 0, false)
        mouseRelease = reaper.ImGui_IsMouseReleased(ctx, 0) 
        isMouseDoubleClickImgui = reaper.ImGui_IsMouseDoubleClicked( ctx,0 )
        -- A popup is a conversation of its own, and the arrows belong to it while it is
        -- up: without this they walked the table underneath at the same time, which took
        -- the focus out of the icon picker and off down the rows behind it.
        local aPopupIsUp = reaper.ImGui_IsPopupOpen(ctx, "",
            reaper.ImGui_PopupFlags_AnyPopupId() | reaper.ImGui_PopupFlags_AnyPopupLevel())
            or keysAreTheDelayWindows

        -- The icon picker takes the keyboard for itself while it is up: it reads plain
        -- letters straight into its search box and has shortcuts of its own, and the
        -- table's shortcuts underneath would answer the same keys -- cmd+F finding an icon
        -- and firing whatever cmd+F does in the table besides.
        --
        -- One frame behind, which is all a flag set while the popup draws can be, and the
        -- frame it opens on is a mouse click rather than a key. Not IsPopupOpen: the
        -- picker's popup is named for the row it belongs to, so there is no one name to ask
        -- about.
        iconPickerIsUp = iconPickerDrawing == true
        iconPickerDrawing = false

        -- What is held, whether a key typed into a field, and whether the picker has the
        -- keyboard to itself: the key commands ask all three.
        key_commands.frame(ctx, iconPickerIsUp and "iconPicker" or nil)

        downArrow = not aPopupIsUp and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_DownArrow())
        upArrow = not aPopupIsUp and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_UpArrow())

        downArrow_pressed = not aPopupIsUp and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_DownArrow())
        upArrow_pressed = not aPopupIsUp and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_UpArrow())

        leftArrow = not aPopupIsUp and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_LeftArrow())
        rightArrow = not aPopupIsUp and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_RightArrow())
        tab = not keysAreTheDelayWindows and reaper.ImGui_IsKeyDown(ctx, reaper.ImGui_Key_Tab())
        mouse_pos_x, mouse_pos_y = reaper.ImGui_GetMousePos(ctx)
        
        draw_list = reaper.ImGui_GetWindowDrawList(ctx)

        --windowWidth = reaper.ImGui_GetWindowSize(ctx) 
        
        reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 16))
        
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_FrameRounding(),math.ceil(appSettings.fontSize/100 * 4))
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing(),math.ceil(appSettings.fontSize/100 * 4), math.ceil(appSettings.fontSize/100 * 4))
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding(),math.ceil(appSettings.fontSize/100 * 3), math.ceil(appSettings.fontSize/100 * 2))
        
        local varAmount = 3
        --reaper.ImGui_SetCursorPosX(ctx,windowWidth / 2 - 440/2)


        if not windowW then 
            windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        end
        
        
        
        reaper.ImGui_BeginGroup(ctx)
        
        reaper.ImGui_PushStyleVar(ctx, reaper.ImGui_StyleVar_ItemSpacing(),math.ceil(appSettings.fontSize/100 * 4), math.ceil(appSettings.fontSize/100 * 2))
        if redCross("CloseApp", math.ceil(appSettings.fontSize/100 * 20)) or key_commands.pressed("window.close") then
            confirmLosingChanges(
                'Close app?',
                'Do you want to close this window.\n\nThis map has changes that are not saved.',
                closeApp, nil, 'Save and close')
        end
        setToolTipFunc(key_commands.withShortcut("Close Articulation Map Creator", "window.close"))


        if expandIcon("autoResizeWindowWidth", math.ceil(appSettings.fontSize/100 * 20), appSettings.autoResizeWindowWidth) or key_commands.pressed("window.autoResize") then
            appSettings.autoResizeWindowWidth = not appSettings.autoResizeWindowWidth
            saveAppSettings()
        end
        setToolTipFunc(key_commands.withShortcut("Auto resize window to table", "window.autoResize"))
        reaper.ImGui_PopStyleVar(ctx)
        
        reaper.ImGui_EndGroup(ctx)
        
        
        reaper.ImGui_SameLine(ctx) 
        --reaper.ImGui_SameLine(ctx, reaper.ImGui_GetCursorPosX(ctx) - 6) 
        if buttons.cogwheel(ctx, "settings", math.ceil(appSettings.fontSize/100 * 44), showSettings, "Show app settings",colorWhite,  colorGrey, colorTransparent, colorDarkGrey, colorTransparent, colorBlack) then
            --showSettings = not showSettings
            reaper.ImGui_OpenPopup(ctx, "App settings")
        end
        setToolTipFunc("Show app settings")
        
        
        reaper.ImGui_SameLine(ctx)
        
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_WindowBg(), 100000)
        
        
        reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 34))
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
        reaper.ImGui_Text(ctx, 'ARTICULATION SCRIPT CREATOR')
        --if reaper.ImGui_Button(ctx, 'ARTICULATION SCRIPT CREATOR') then
            --showSettings = not showSettings 
        --end
        reaper.ImGui_PopStyleColor(ctx, 3)
        reaper.ImGui_PopFont(ctx)
        --if devMode then 
        reaper.ImGui_SameLine(ctx)
        reaper.ImGui_TextColored(ctx, colorGrey, "(" .. tostring(articulationScriptCreatorVersionText) .. ")")
        --end
        
        function appSettingsButtons() 
            local license = require("check_license")
            local email = license.registered_license()
            local licenseText = email and ("Licensed to: " .. email) or "No license"
            
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey)
            if reaper.ImGui_Button(ctx, licenseText) then
                license.openLicenseWindow(true)  
            end 
            reaper.ImGui_PopStyleColor(ctx, 2)
            
            ret, val = reaper.ImGui_Checkbox(ctx, "Always overwrite maps", appSettings.alwaysOverwriteApps)
            if ret then 
                appSettings.alwaysOverwriteApps = val
                saveAppSettings()
            end 
            ret, val = reaper.ImGui_Checkbox(ctx, "Always embed UI in TCP", appSettings.alwaysEmbedUi)
            if ret then 
                appSettings.alwaysEmbedUi = val
                saveAppSettings()
            end

            -- Low-latency monitoring bypasses effects that report latency, which silences
            -- an articulation script using PDC completely. Turning the script's own PDC
            -- off instead keeps it working, for the selected track, while that mode is on.
            if appSettings.adaptivePdc == nil then appSettings.adaptivePdc = true end
            ret, val = reaper.ImGui_Checkbox(ctx, "Adaptive PDC in low latency mode", appSettings.adaptivePdc)
            if ret then
                appSettings.adaptivePdc = val
                saveAppSettings()
            end
            setToolTipFunc("While low-latency monitoring is on, REAPER bypasses effects that report latency -- including an articulation script using PDC, which then stops responding at all.\n\nThis turns the script's own Use PDC off for the selected track instead, and puts it back when low latency ends or the selection moves.")

            if appSettings.adaptivePdc then
                reaper.ImGui_Indent(ctx)
                if appSettings.adaptivePdcUsePlaybackOffset == nil then appSettings.adaptivePdcUsePlaybackOffset = true end
                ret, val = reaper.ImGui_Checkbox(ctx, "Use media playback offset meanwhile", appSettings.adaptivePdcUsePlaybackOffset)
                if ret then
                    appSettings.adaptivePdcUsePlaybackOffset = val
                    saveAppSettings()
                end
                setToolTipFunc("With PDC off the script still delays by its own figure and nothing compensates, so notes play late.\n\nThe track's media playback offset does the same job as PDC without reporting latency, so it stands in while PDC is off and the timing stays right. Put back with everything else afterwards.")
                reaper.ImGui_Unindent(ctx)
            end

            -- Low-latency monitoring bypasses effects that report latency, which switches
            -- an articulation script off entirely and the track stops responding.
            if appSettings.keepScriptsInLowLatency == nil then appSettings.keepScriptsInLowLatency = true end
            ret, val = reaper.ImGui_Checkbox(ctx, "Keep articulation scripts working in low latency mode", appSettings.keepScriptsInLowLatency)
            if ret then
                appSettings.keepScriptsInLowLatency = val
                saveAppSettings()
            end
            setToolTipFunc("Low-latency monitoring switches off effects that report latency, which includes an articulation script using PDC -- the track then stops responding to articulations.\n\nThis asks ReaLLM to leave those scripts alone. Nothing is changed in the script itself.\n\nWithout ReaLLM installed this does nothing.") 
            setToolTipFunc("When adding a script to a track, embed the UI in the TCP")
            
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.auditionNote = reaper.ImGui_SliderInt(ctx, "Audition Note", appSettings.auditionNote or 64, 0, 127, allNoteValuesMap[appSettings.auditionNote])
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Select which note to send when auditioning articulations")
             
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.auditionVelocity = reaper.ImGui_SliderInt(ctx, "Audition Velocity", appSettings.auditionVelocity or 64, 0, 127)
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Select which note to send when auditioning articulations")
            
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.tableSizeTitle = reaper.ImGui_SliderInt(ctx, "Title column size", appSettings.tableSizeTitle or 120, 60, 300)
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Set the width of the Title column. If you use long names you might want it wider")
            
            reaper.ImGui_SetNextItemWidth(ctx, 127)
            ret, appSettings.tableSizeGroup = reaper.ImGui_SliderInt(ctx, "Group column size", appSettings.tableSizeGroup or 120, 60, 300)
            if ret then 
                saveAppSettings()
            end 
            setToolTipFunc("Set the width of the Group column. If you use long names you might want it wider")
            
            reaper.ImGui_SetNextItemWidth(ctx, 150)
            ret, appSettings.tableIconSize = reaper.ImGui_SliderInt(ctx, "Icon size",
                appSettings.tableIconSize or 100, 50, 300)
            if ret then
                saveAppSettings()
            end
            setToolTipFunc("How big the icons are drawn in the table, against the text beside them.\n" ..
                "A row grows to hold its icon, so this also sets how tall the rows are.")
            
            reaper.ImGui_Separator(ctx)
            
            
            reaper.ImGui_SetNextItemWidth(ctx, 150)
            ret, appSettings.fontSize = reaper.ImGui_SliderInt(ctx, "Size", appSettings.fontSize, 50, 200)
            if ret then  
                saveAppSettings()
            end
            
            ret, val = reaper.ImGui_Checkbox(ctx, "Auto resize window width", appSettings.autoResizeWindowWidth)
            if ret then 
                appSettings.autoResizeWindowWidth = val
                saveAppSettings()
            end 
            --[[ 
            ret, val = reaper.ImGui_Checkbox(ctx, "Auto resize window height", appSettings.autoResizeWindowHeight)
            if ret then 
                appSettings.autoResizeWindowHeight = val
                saveAppSettings()
            end 
             ]]
            reaper.ImGui_Separator(ctx)

            
            if reaper.ImGui_Button(ctx, 'Batch update all jsfx used in session.') then  
                batchUpdateAlljsfxInSession() 
            end                      
            setToolTipFunc("This will re-export all jsfx used in the focused session, using the latest script version, and update them on all the tracks.")
            
            
            if reaper.ImGui_Button(ctx, 'Batch update all articulation scripts installed.') then                 
                articulation_scripts_list = get_articulation_scripts(articulationScriptsPath)
                export.batchUpdateAllArticulationsScripts(articulation_scripts_list) 
            end                      
            setToolTipFunc("This will update all articulation scripts (jsfx) installed using the latest script version.\nThis will NOT update the articulation scripts in the session.")

            reaper.ImGui_Separator(ctx)

            -- Every key the Creator answers to, in a window of its own beside this one.
            if reaper.ImGui_Button(ctx, "Key commands...") then
                keyCommandsWindowOpen = true
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            setToolTipFunc("See and change every key command in the Creator, reset them, or export and import them.")

            reaper.ImGui_Separator(ctx)

            if reaper.ImGui_BeginMenu(ctx, "Export") then
                local exportTip = "Copies rows as tab-separated values (TSV) to the clipboard.\nPaste directly into Google Sheets or Excel: each column becomes a cell, each row becomes a new line."
                if reaper.ImGui_MenuItem(ctx, "Export selected rows") then
                    exportArticulationSetToClipboard(false, true)
                end
                setToolTipFunc(exportTip)
                if reaper.ImGui_MenuItem(ctx, "Export selected rows with headers") then
                    exportArticulationSetToClipboard(true, true)
                end
                setToolTipFunc(exportTip)
                if reaper.ImGui_MenuItem(ctx, "Export all rows") then
                    exportArticulationSetToClipboard(false, false)
                end
                setToolTipFunc(exportTip)
                if reaper.ImGui_MenuItem(ctx, "Export all rows with headers") then
                    exportArticulationSetToClipboard(true, false)
                end
                setToolTipFunc(exportTip)
                reaper.ImGui_EndMenu(ctx)
            end
            setToolTipFunc("Copy rows as tab-separated values (TSV) to the clipboard, ready to paste into Google Sheets or Excel.")

            reaper.ImGui_Separator(ctx)

            if reaper.ImGui_BeginMenu(ctx, "Extra") then
                if reaper.ImGui_MenuItem(ctx, "Reset server settings") then
                    reaper.DeleteExtState("articulationServerExtState", "settings", true)
                end
                setToolTipFunc("Removes all stored background server settings. The server will revert to defaults on next restart.")
                reaper.ImGui_EndMenu(ctx)
            end

            -- Only on a development machine, because there is nothing to switch anywhere
            -- else. Off means the Creator draws itself the way it does for everybody else
            -- -- the dev-only tabs, columns and buttons go -- and nothing else changes: the
            -- same files are loaded either way, and a map saved with it off is the same map.
            if devModeReal then
                reaper.ImGui_Separator(ctx)
                ret, val = reaper.ImGui_Checkbox(ctx, "Developer mode", devMode)
                if ret then
                    appSettings.devModeHidden = not val
                    applyDevMode()
                    saveAppSettings()
                end
                setToolTipFunc("Off shows the Creator as it looks to everybody else: the unfinished tabs, columns and buttons are hidden.\n\nA view only. The same files are loaded either way, nothing about a map changes, and this is only here on your own machine.")
            end
        end
        
        
        
        if reaper.ImGui_BeginPopup(ctx, "App settings") then
            appSettingsButtons() 
            reaper.ImGui_EndPopup(ctx)
        end
        
        
        --if reaper.ImGui_BeginMenu(ctx, "Options") then
            
            
        --    reaper.ImGui_EndMenu(ctx)
        --end
        
        
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TabSelected(), colorTabSelected)
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_TabHovered(), colorTabHovered)
        --reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Tab(), colorTab)

        --reaper.ImGui_SameLine(ctx)
        --reaper.ImGui_InvisibleButton(ctx, "close", 30, 30) 
        --reaper.ImGui_SameLine(ctx)  
        --headerWidth = reaper.ImGui_GetCursorPosX(ctx) 
        --reaper.ImGui_NewLine(ctx)
        
        --windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        --if not lastWindowW or lastWindowW ~= windowW then
        --    lastWindowW = windowW
        --end
        --reaper.ImGui_SameLine(ctx, lastWindowW - 30)
        function separatorLine(name, var)
            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), _G[var] and colorGrey or colorWhite)
            reaper.ImGui_SeparatorText(ctx, name .. (_G[var] and  " [ click to unfold]" or ""))
            if reaper.ImGui_IsItemClicked(ctx) and var then 
                _G[var] = not _G[var]
            end
            reaper.ImGui_PopStyleColor(ctx)
        end


        local importClipboardButton = {
                name = "Import clipboard", refocus = true, command = "map.importClipboard", sameLine = true, func = function() importArticulationSet() end,
                tip = 'Import clipboard.\n - A new line is a new row.\n - tabs separates columns (like copying from google sheet) and if no tab is used we look for ";" as columns seperator.\n\n-Example:\nShort;C0;10\nLong;D0;11\nFX;E0;12\n\nCan also import "//json:{...}" string from Articulation Script JSFX'
                }
        
        
        

        local separatorText = (hideInstrumentButtons and mapName) and mapName or "Instruments"
        separatorLine(separatorText, "hideInstrumentButtons")
        
        if true then 
            -- mapName = "test"
            -- reaper.ImGui_Text(ctx, 'Map name: ' .. mapName) 
            -- Infinite Brass Trumpet
            if not mapName then
                reaper.ImGui_Text(ctx, "Write a name for a new map:")
                if not focusNameInput or focusNameInput > 10 then
                    reaper.ImGui_SetKeyboardFocusHere(ctx);
                    focusNameInput = 0
                end
                reaper.ImGui_SetNextItemWidth(ctx, math.ceil(appSettings.fontSize/100 * 540))
                if not initialMapName then initialMapName = "" end
                ret, initialMapName = reaper.ImGui_InputText(ctx, "##nameinput", initialMapName)--, reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                
                dropFiles("mapName")
                
                local disable = not initialMapName or initialMapName == ""
                if disable then reaper.ImGui_BeginDisabled(ctx) end
                if reaper.ImGui_Button(ctx, 'Continue##name') or (enter and not popup and initialMapName ~= "") then  
                    mapName = initialMapName; 
                    initialMapName = nil
                    enter = false
                end
                reaper.ImGui_SameLine(ctx)
                reaper.ImGui_TextColored(ctx, colorGrey, "(enter)")
                if disable then reaper.ImGui_EndDisabled(ctx) end
            
                
                if not reaper.ImGui_IsItemFocused(ctx) and not popupOkCancelTitle and focusNameInput then
                    --focusNameInput = focusNameInput + 1
                end
            elseif not hideInstrumentButtons then 
                -- reaper.ImGui_TextColored(ctx,0x777777FF,"Map name:")
                -- reaper.ImGui_SameLine(ctx)
                
                reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 30))
                if reaper.ImGui_Button(ctx, mapName .. "##mapname", math.ceil(appSettings.fontSize/100 * 540)) or key_commands.pressed("map.rename") then
                    popup = "Name"
                    mapNameButton = ""
                    popupStringName = mapName or ""
                end
                dropFiles("mapName")
                reaper.ImGui_PopFont(ctx)

                setToolTipFunc("Click to rename map")
                local renameShortcut = key_commands.shortcutText("map.rename")
                if renameShortcut then
                    reaper.ImGui_SameLine(ctx)
                    reaper.ImGui_TextColored(ctx, 0x777777FF, renameShortcut)
                end
              
            end
    
            function newMap()
                confirmLosingChanges(
                    'Create new script?',
                    'Do you want to create a new articulation script.\n\nThis map has changes that are not saved.',
                    resetCreator, nil, 'Save and new')
            end
    

            
            function popupOkCancel(title, message, func, funcVal, saveLabel)
                -- Always center this window when appearing
                local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
                reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
                
                if reaper.ImGui_BeginPopupModal(ctx, title, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
                  reaper.ImGui_Text(ctx, message)
                  reaper.ImGui_NewLine(ctx)
                  reaper.ImGui_Separator(ctx)
                
                  --static int unused_i = 0;
                  --ImGui.Combo("Combo", &unused_i, "Delete\0Delete harder\0");
                
                  --ImGui.PushStyleVar(ctx, ImGui.StyleVar_FramePadding, 0, 0)
                  --rv,popups.modal.dont_ask_me_next_time =
                  --  ImGui.Checkbox(ctx, "Don't ask me next time", popups.modal.dont_ask_me_next_time)
                  --ImGui.PopStyleVar(ctx)
                
                  -- Plain enter answers this one; cmd and enter answers the save, so the
                  -- two do not both fire on the same keystroke.
                  if reaper.ImGui_Button(ctx, actionLabelFrom(saveLabel), 120, 0) or (enter and not cmd) then  
                      func(funcVal)
                      reaper.ImGui_CloseCurrentPopup(ctx)  
                      popupOkCancelTitle = nil
                      popupOkCancelSaveLabel = nil
                  end
                  reaper.ImGui_SetItemDefaultFocus(ctx)

                  -- Saving first is the answer most people want, and the one that was
                  -- missing: the question used to be lose it or stay here.
                  if saveLabel then
                      reaper.ImGui_SameLine(ctx)
                      -- On the key coming up, as cmd and enter always was: answered on the
                      -- way down, the enter still to come up would answer whatever the save
                      -- asks next -- the overwrite question takes plain enter as overwrite.
                      local saveAsked = reaper.ImGui_Button(ctx, saveLabel, 160, 0)
                          or key_commands.released("dialog.save")
                      setToolTipFunc(key_commands.withShortcut("Save the map first, then go on", "dialog.save"))
                      if saveAsked then
                          export.createObjectForExport()
                          markMapSaved()
                          func(funcVal)
                          reaper.ImGui_CloseCurrentPopup(ctx)
                          popupOkCancelTitle = nil
                          popupOkCancelSaveLabel = nil
                      end
                  end

                  reaper.ImGui_SameLine(ctx)
                  if reaper.ImGui_Button(ctx, 'Cancel', 120, 0) or escape then 
                      reaper.ImGui_CloseCurrentPopup(ctx) 
                      popupOkCancelTitle = nil
                      popupOkCancelSaveLabel = nil
                  end
                  reaper.ImGui_EndPopup(ctx)
                end
            end
            
            
            
            function popupOk(title, message)
                -- Always center this window when appearing
                local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
                reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
                
                if reaper.ImGui_BeginPopupModal(ctx, title, nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
                  reaper.ImGui_Text(ctx, message)
                  reaper.ImGui_NewLine(ctx)
                  reaper.ImGui_Separator(ctx)
                
                  if reaper.ImGui_Button(ctx, 'OK', 120, 0) or enter then  
                      reaper.ImGui_CloseCurrentPopup(ctx)  
                      popupOkCancelTitle = nil
                  end
                  reaper.ImGui_SetItemDefaultFocus(ctx)
                  reaper.ImGui_EndPopup(ctx)
                end
            end
            
            
            
            local firstArticulationPath = getFirstArticulationMapFXJsonLine(true)
            
             
            local buttonsData = {
            {
              name = "New", command = "map.new", sameLine = false, func = function() newMap() end, tip = 'Create a new map', hide = not mapName
            },{
              name = "Edit first selected", command = "map.editFirstSelected", sameLine = true, func = function() editFirstSelected(firstArticulationPath) end,
              tip = "Edit articulation map on first selected track.", 
              disabled = not firstArticulationPath, 
              disabledText = "No articulation map matching this format on selected track"
            },{
              name = "Open", command = "map.open", sameLine = false,
              func = function()
                  -- The same question as New or Close: opening another map loses this
                  -- one, so it is asked about in the same way, and the browser is only
                  -- reached once that is settled.
                  confirmLosingChanges(
                      'Open another articulation script?',
                      'Open another articulation script.\n\nThis map has changes that are not saved.',
                      openScriptBrowserForOpening, nil, 'Save and open')
              end,
              tip = "Open an existing articulation map, from the Scripts Browser.\n" ..
                    "Shift-click or right-click to import from elsewhere.",
              menu = function()
                  if reaper.ImGui_Selectable(ctx, "Open from the Scripts Browser") then
                      openScriptBrowserForOpening()
                      reaper.ImGui_CloseCurrentPopup(ctx)
                  end
                  setToolTipFunc("The maps in your articulation scripts folder, with\n" ..
                      "what is in each one and a search over the lot.")

                  -- Named after the thing the system actually calls it, so the item
                  -- reads as an instruction rather than as jargon.
                  local browserName = file_handling.fileManagerName()
                  if reaper.ImGui_Selectable(ctx, "Open from " .. browserName .. "...") then
                      local picked, path = reaper.GetUserFileNameForRead(
                          "", "Open an articulation map from another program", "")
                      if picked and path and path ~= "" then
                          -- Asked after the file is chosen rather than before it:
                          -- choosing is how people change their mind, and a question in
                          -- front of the dialog is one they must answer to get to it.
                          openMapFile(mapKindOf(path), path)
                      end
                      reaper.ImGui_CloseCurrentPopup(ctx)
                  end
                  -- One line per format, from the same list everything else uses, so
                  -- the tip cannot fall behind what can actually be opened.
                  local lines = { "Open a map from anywhere on disk:" }
                  for _, entry in ipairs(mapFormatsInOrder()) do
                      local what = " - a " .. entry.format.label .. " (." .. entry.ext .. ")"
                      if entry.ext == "jsfx" then
                          what = " - an articulation script from outside the articulation scripts folder"
                      end
                      lines[#lines + 1] = what
                  end
                  setToolTipFunc(table.concat(lines, "\n"))
              end
            },{
              name = "Folder", command = "map.folder", sameLine = true, func = function() openArticulationFolder() end,
              tip = "Show folder containing articulation maps."
            },{
              name = "Save", command = "map.save", sameLine = true, func = function() export.createObjectForExport(); markMapSaved() end,
              tip = "Save the current map", hide = #tableInfo == 0, buttonType = "action"
            }}
            for _, data in ipairs(buttonsData) do
                createMappingButton(data, hideInstrumentButtons and mapName) 
            end

            
            if devMode then 
                if not mapName or #tableInfo == 0 then 
                    reaper.ImGui_SameLine(ctx)
                    
                    createMappingButton(importClipboardButton, hideInstrumentButtons and mapName) 
                end
            end

            -- OLD EEL
            --strlen(#Buf) > 3 ? ( 
            --    c = str_getchar(#Buf, 3);
            --    str_setchar(#first, 0, c);
            --    InputTextCallback_DeleteChars(0, strlen(#Buf));
            --    InputTextCallback_InsertChars(0, #first);
            --);

            -- NOW WE ARE ABLE TO LOOK THROUGH AND ENSURE IT's only one character. It would be great to be able to match it to a string specifically
            if not reaper.ImGui_ValidatePtr(filterFunction3Characters, 'ImGui_Function*') then
                filterFunction3Characters = reaper.ImGui_CreateFunctionFromEEL([[                
                    len = strlen(#Buf);
                    len > 3 ? (
                        c = str_getchar(#Buf, 3);
                        str_setchar(#first, 0, c);
                        InputTextCallback_DeleteChars(0, strlen(#Buf));
                        InputTextCallback_InsertChars(0, #first);
                    ) : (
                        len > 0 ? (
                            // ---- manual integer parse ----
                            val = 0;
                            i = 0;

                            loop(len,
                                c = str_getchar(#Buf, i, 'cu');
                                (c >= 48 && c <= 57) ? (
                                    val = val * 10 + (c - 48);
                                    i += 1;
                                ) : (
                                    i = len; // break loop
                                );
                            );

                            // ---- clamp ----
                            val > 127 ? (
                                InputTextCallback_DeleteChars(0, len);
                                InputTextCallback_InsertChars(0, "127");
                            );
                        );
                    );
                ]])
                reaper.ImGui_Function_SetValue_String(filterFunction3Characters, '#allowed', reaper.ImGui_InputTextFlags_CallbackEdit())
                -- Kept for as long as the window is. A function left unattached is destroyed
                -- after any frame no cell used it -- no map open, the rows that use it
                -- scrolled away, every velocity cell taking a toggle -- and this made a new
                -- one every such frame, until ReaImGui stopped the script with "excessive
                -- creation of short-lived resources". The same goes for each one below.
                reaper.ImGui_Attach(ctx, filterFunction3Characters)
            end

            -- The same cell, on a layer that holds a single articulation.
            --
            -- A T stands in for the number there and follows the toggle instead -- see
            -- mapping_handling.toggleValue -- and T is a letter, which CharsDecimal would never
            -- let through. So that flag comes off on those cells and this does the whole job:
            -- a lone T, or digits up to 127, and nothing else.
            if not reaper.ImGui_ValidatePtr(filterFunction3CharactersOrToggle, 'ImGui_Function*') then
                filterFunction3CharactersOrToggle = reaper.ImGui_CreateFunctionFromEEL([[
                    len = strlen(#Buf);
                    len > 0 ? (
                        c0 = str_getchar(#Buf, 0, 'cu');
                        (c0 == 84 || c0 == 116) ? (
                            // A T is the whole cell: whatever is typed after it is dropped, and a
                            // lower case t is shown as the upper case the map stores.
                            InputTextCallback_DeleteChars(0, len);
                            InputTextCallback_InsertChars(0, "T");
                        ) : (
                            // Digits only, three at most, never above 127.
                            tmp = #;
                            strcpy(tmp, "");
                            val = 0;
                            i = 0;
                            loop(len,
                                c = str_getchar(#Buf, i, 'cu');
                                (c >= 48 && c <= 57 && strlen(tmp) < 3) ? (
                                    strcat(tmp, sprintf(#, "%c", c));
                                    val = val * 10 + (c - 48);
                                );
                                i += 1;
                            );
                            val > 127 ? (
                                strcpy(tmp, "127");
                            );
                            InputTextCallback_DeleteChars(0, len);
                            InputTextCallback_InsertChars(0, tmp);
                        );
                    );
                ]])
                reaper.ImGui_Function_SetValue_String(filterFunction3CharactersOrToggle, '#allowed', reaper.ImGui_InputTextFlags_CallbackEdit())
                reaper.ImGui_Attach(ctx, filterFunction3CharactersOrToggle)
            end

            -- NOW WE ARE ABLE TO LOOK THROUGH AND ENSURE IT's only one character. It would be great to be able to match it to a string specifically
            if not reaper.ImGui_ValidatePtr(filterFunction4Characters, 'ImGui_Function*') then
                filterFunction4Characters = reaper.ImGui_CreateFunctionFromEEL([[
                    len = strlen(#Buf);

len > 0 ? (
    c0 = str_getchar(#Buf, 0);  // raw, no case conversion
    isDigit = (c0 >= 48) && (c0 <= 57);

    isDigit ? (
        // ---- manual integer parse ----
        val = 0;
        i = 0;

        loop(len,
            c = str_getchar(#Buf, i, 'cu');
            (c >= 48 && c <= 57) ? (
                val = val * 10 + (c - 48);
                i += 1;
            ) : (
                i = len; // break loop
            );
        );

        // ---- clamp ----
        val > 127 ? (
            InputTextCallback_DeleteChars(0, len);
            InputTextCallback_InsertChars(0, "127");
        );
        val < 10 && len > 1 ? (
            InputTextCallback_DeleteChars(0, len);
            InputTextCallback_InsertChars(0, sprintf(#, "%d", val));
        );
    )
    : (
        // ---- text mode: note name validation ----
        tmp = #;
        strcpy(tmp, "");
        valid = 1;
        complete = 0;

        // --- Character 0: must be A-G (force uppercase) ---
        c0u = str_getchar(#Buf, 0, 'cu');  // uppercase version for comparison
        (c0u >= 97 && c0u <= 122) ? c0u -= 32;
        (c0u == 65 || c0u == 67 || c0u == 68 || c0u == 69 || c0u == 70 || c0u == 71 ||  // A,C,D,E,F,G
         c0u == 66) ? (  // B
            strcat(tmp, sprintf(#, "%c", c0u));  // append uppercase
        ) : (
            valid = 0;
        );

        // --- Character 1: '#', 'b', '-', or digit 0-8 ---
        (valid && len >= 2) ? (
            c1 = str_getchar(#Buf, 1);  // raw

            (c1 >= 48 && c1 <= 56) ? (  // digit 0-8 => complete
                strcat(tmp, sprintf(#, "%c", c1));                 
                complete = 1;
            ) :
            ((c1 == 35 || c1 == 83 || c1 == 115) && // '#'
            (c0u == 65 || c0u == 67 || c0u == 68 || c0u == 70 || c0u == 71) // A,C,D,F,G              
            ) ? (  
                strcat(tmp, "#"); 
            ) :
            ((c1 == 98 || c1 == 66 || c1 == 70 || c1 == 102) && // 'b' or 'B' => force lowercase
            (c0u == 65 || c0u == 66 || c0u == 68 || c0u == 69 || c0u == 71) // A,B,D,E,G              
            ) ? (  
                strcat(tmp, "b");
                c1 = 98;  // normalize c1 so char 2 check works correctly
            ) :
            (c1 == 45) ? (  // '-'
                strcat(tmp, "-");
            ) : (
                valid = 0;
            );
        );

        // --- Character 2: digit 0-8, or '-' if c1 was '#' or 'b' ---
        (valid && !complete && len >= 3) ? (
            c2 = str_getchar(#Buf, 2);  // raw

            (c2 >= 48 && c2 <= 56) ? (  // digit 0-8 => complete
                strcat(tmp, sprintf(#, "%c", c2));
                complete = 1;
            ) :
            (c2 == 45 && (c1 == 35 || c1 == 98)) ? (  // '-' after '#' or 'b'
                strcat(tmp, "-");
            ) : (
                valid = 0;
            );
        );

        // --- Character 3: digit 0-8 only ---
        (valid && !complete && len >= 4) ? (
            c3 = str_getchar(#Buf, 3);  // raw

            (c3 >= 48 && c3 <= 56) ? (  // digit 0-8 => complete
                strcat(tmp, sprintf(#, "%c", c3));
                complete = 1;
            ) : (
                valid = 0;
            );
        );

        // --- If complete and user typed more, start over with new char ---
        (complete && len > strlen(tmp)) ? (
            newc = str_getchar(#Buf, len - 1, 'cu');  // uppercase for comparison
            (newc == 65 || newc == 66 || newc == 67 || newc == 68 || newc == 69 || newc == 70 || newc == 71) ? (
                InputTextCallback_DeleteChars(0, len);
                strcpy(tmp, "");
                tmp += newc;
                InputTextCallback_InsertChars(0, tmp);
            ) : (
                // not a valid note start, truncate back to completed note
                InputTextCallback_DeleteChars(0, len);
                InputTextCallback_InsertChars(0, tmp);
            );
        ) : (
            // Normal case: replace buffer with validated/corrected string
            valid ? (
                //strlen(tmp) != len ? (
                    InputTextCallback_DeleteChars(0, len);
                    InputTextCallback_InsertChars(0, tmp);
                //);
            ) : (
                // Invalid: truncate to what was valid so far
                InputTextCallback_DeleteChars(0, len);
                InputTextCallback_InsertChars(0, tmp);
            );
        );
    );
);
                ]])
                reaper.ImGui_Function_SetValue_String(filterFunction4Characters, '#allowed', reaper.ImGui_InputTextFlags_CallbackEdit())
                reaper.ImGui_Attach(ctx, filterFunction4Characters)
            end
        end
        
        local legatoSelection = {"First", "Legato", "Repeated", "First+Repeated", "Any"}
        local legatoInfo = {"Trigger on the first note of a phrase.\nOn a row with no lanes, every note is made the first of one.\nThis is only useful for monophonic material.","Trigger on notes connected to the first note, eg the legato note after.", "Trigger if a note is repeated by being connected to the previous note", "Trigger if a note is the first note or repeated by being connected to the previous note", "Trigger anytime. This might be useful when using layers"}
        local legatoKeys = {"F", "L", "R", "X", "A"}

        local liveArticulationSelection = {"Live"}
        local liveArticulationInfo = {""}
        local liveArticulationKeys = {"L"}

        if mapName then
            --reaper.ImGui_Separator(ctx)
            reaper.ImGui_Spacing(ctx)
            if #tableInfo == 0 then
                reaper.ImGui_Text(ctx, "Amount of new articaultions to add:")
                if not focusTrackAmountInput then
                    reaper.ImGui_SetKeyboardFocusHere(ctx);
                    focusTrackAmountInput = true
                end
                if not initialArticulationAmount then initialArticulationAmount = 1 end
                ret, initialArticulationAmount = reaper.ImGui_InputText(ctx, "##art", initialArticulationAmount, reaper.ImGui_InputTextFlags_CharsDecimal())-- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                
                dropFiles("articulation")
                if reaper.ImGui_Button(ctx, 'Continue##artAmount') or (enter) then  
                   if initialArticulationAmount and initialArticulationAmount ~= "" and tonumber(initialArticulationAmount) then
                        --#tableInfo = tonumber(stringInput)
                        addArticulation(tonumber(initialArticulationAmount))
                        initialArticulationAmount = nil
                    end
                end

                reaper.ImGui_SameLine(ctx)
                reaper.ImGui_TextColored(ctx, colorGrey, "(enter)")

                

                

            else  
                if reaper.ImGui_BeginTabBar(ctx, 'MyTabBar') then  
                    
                    
                    
                    -- The filter band of the table, from the registry: the band decides whether
                    -- filter lanes are on offer, and it was written out here by hand as well.
                    local filterNames = features.inGroup("filter")
                    local hasFilterMapping = false
                    for _, filterMappings in ipairs(filterNames) do
                        if mappingType then
                            for _, exisitingMappings in ipairs(mappingType) do
                                if filterMappings == exisitingMappings then
                                    hasFilterMapping = true
                                    break
                                end
                            end
                        end
                    end
                    
                    --mappingsFlag = reaper.ImGui_TabItemFlags_SetSelected()
                    tipTable = {}
                    openMappingsTab = key_commands.pressed("tab.mappings")
                    settingsTabFlag = openMappingsTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Mappings', openMappingsTab, settingsTabFlag) then
                        setToolTipFunc(key_commands.useText("tab.mappings", "select tab"))
                        scriptShared = false
                        
                        reaper.ImGui_BeginGroup(ctx)
                        --
                        separatorLine("Mappings & filters", "hideMappingsButtons")
                        
                        --if not hideMappingsButtons then 
                            --reaper.ImGui_Separator(ctx)
                            --if reaper.ImGui_BeginChild(ctx, 'mappingChild', 300, 320, reaper.ImGui_ChildFlags_Border() | reaper.ImGui_ChildFlags_ResizeY()) then
                            mappingX, MappingY = reaper.ImGui_GetCursorPos(ctx)
                            buttonsData = features.buttons("mappings")
                            
                            
                            if not hideMappingsButtons then 
                                reaper.ImGui_BeginGroup(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Mappings:")
                            end
                            
                            for _, data in ipairs(buttonsData) do
                                createMappingButton(data, hideMappingsButtons) 
                                tipTable[data.triggerName] = data.tip
                            end
                            
                                
                            if not hideMappingsButtons then 
                                reaper.ImGui_EndGroup(ctx)
                                reaper.ImGui_SameLine(ctx)
                                MappingEndsX, MappingEndsY = reaper.ImGui_GetCursorPos(ctx)
                            end
                            
                            --reaper.ImGui_SameLine(ctx)
                            --reaper.ImGui_SetCursorPos(ctx, mappingX + 160, MappingY)
                            
                            --reaper.ImGui_Separator(ctx) 
                            if not hideMappingsButtons then 
                                reaper.ImGui_BeginGroup(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Filter incoming:")  
                            end
                            
                            local buttonsData = features.buttons("filters")

                            for _, data in ipairs(buttonsData) do
                                createMappingButton(data, hideMappingsButtons) 
                                --table.insert(filterNames, data.triggerName)
                                tipTable[data.triggerName] = data.tip
                            end 
                            
                            
                            function findMainRowForArticulationLane(laneName)
                                local newTable = {}
                                local laneAmount = 0
                                local typeTable = tableInfo.Title 
                                rowFromName = laneName:gsub("!!Lane:","")
                                for i = 1, #tableInfo do
                                    if typeTable[i] and typeTable[i]:match("!!Lane") ~= nil then
                                        laneAmount = laneAmount + 1
                                    end
                                    if tostring(i - laneAmount) == tostring(rowFromName) then
                                        return i
                                    end
                                end
                            end
                                
                                
                                
                            if not hideMappingsButtons then 
                                reaper.ImGui_EndGroup(ctx)
                                reaper.ImGui_SameLine(ctx) 
                                reaper.ImGui_BeginGroup(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Extras:")  
                            end
                            --reaper.ImGui_SetCursorPos(ctx, mappingX + 430, MappingY)
                            
                            --reaper.ImGui_Separator(ctx) 
                                
                                
                            -- Laid out in as many columns as the registry asks for. Which
                            -- button is in which column, and where in it, is in the
                            -- registry with everything else about that column; the extras
                            -- are one stack at the moment, and were two when there were
                            -- eleven of them and one stack stood taller than the table
                            -- beside it.
                            for which, buttonsData in ipairs(features.buttonColumns("extras")) do
                                if which > 1 and not hideMappingsButtons then
                                    reaper.ImGui_EndGroup(ctx)
                                    reaper.ImGui_SameLine(ctx)
                                    reaper.ImGui_BeginGroup(ctx)
                                    -- The first column has "Extras:" over it, so the second
                                    -- gets an empty line of its own: without it the two
                                    -- stacks start at different heights.
                                    reaper.ImGui_Text(ctx, " ")
                                end
                                for _, data in ipairs(buttonsData) do
                                    createMappingButton(data, hideMappingsButtons) 
                                    tipTable[data.triggerName] = data.tip
                                end
                            end

                            -- The columns that are about how a map reads rather than what
                            -- it sends: the names it is grouped by, the colours those are
                            -- drawn in, the icons before them, and the numbers a surface
                            -- addresses a key by. Not one of them changes a note; every
                            -- one of them changes what you see, which is what puts them
                            -- together and takes them out of Extras.
                            if not hideMappingsButtons then
                                reaper.ImGui_EndGroup(ctx)
                                reaper.ImGui_SameLine(ctx)
                                reaper.ImGui_BeginGroup(ctx)
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Organize and look:")
                            end

                            for _, buttonsData in ipairs(features.buttonColumns("look")) do
                                for _, data in ipairs(buttonsData) do
                                    createMappingButton(data, hideMappingsButtons)
                                    tipTable[data.triggerName] = data.tip
                                end
                            end

                            if not hideMappingsButtons then 
                                reaper.ImGui_EndGroup(ctx)
                            end
                            
                            --reaper.ImGui_SameLine(ctx)
                            --headerWidth = reaper.ImGui_GetCursorPosX(ctx)
                            --reaper.ImGui_NewLine(ctx)
                            
                            
                            --reaper.ImGui_SetCursorPos(ctx, mappingX, MappingEndsY + 50)
                        --end
                        
                        reaper.ImGui_EndGroup(ctx)
                        
                        
                        
                        separatorLine("Edit", "hideEditButtons")
                        
                        --if not hideEditButtons then 
                        function selectAllRows()
                            for r = 1, #tableInfo do
                                selectedArticulations[r] = r
                            end
                        end
        
        
                        if deleteRowsAction then
                            if deleteRowsAction > 4 then
                                deleteRows()
                                deleteRowsAction = nil
                            else
                                deleteRowsAction = deleteRowsAction + 1
                            end
                        end
                        
                        if moveRowsAction then
                            if moveRowsAction > 4 then
                                moveRows(moveRowsDirection)
                                moveRowsAction = nil
                            else
                                moveRowsAction = moveRowsAction + 1
                            end
                        end
                        
                        --reaper.ImGui_Spacing(ctx)
                        local editButtonsData = {{
                            name = "Add Articulation", command = "art.add",
                            func = function() addArticulation() end,
                            tip = "Adds an articulation after the selection, or at the end when\n" ..
                                  "nothing is selected.\nShift-click or right-click for where to put it.",
                            menu = function()
                                for _, item in ipairs(articulationInsertPlaces()) do
                                    if not item.possible then reaper.ImGui_BeginDisabled(ctx) end
                                    if reaper.ImGui_Selectable(ctx, item.label) then
                                        addArticulation(nil, item.where)
                                        reaper.ImGui_CloseCurrentPopup(ctx)
                                    end
                                    if not item.possible then reaper.ImGui_EndDisabled(ctx) end
                                end
                            end,
                        },{
                            name = "Add Multiple Articulations", triggerName = "Art", command = "art.addMultiple", buttonType = "popup", sameLine = true,
                            tip = "Asks how many to add, then adds them after the selection, or at\n" ..
                                  "the end when nothing is selected.\n" ..
                                  "Shift-click or right-click for where to put them.",
                            -- The same three places the single one offers. Chosen here and
                            -- acted on when the number is given: the popup is what asks how
                            -- many, and this only says where they go.
                            menu = function()
                                for _, item in ipairs(articulationInsertPlaces()) do
                                    if not item.possible then reaper.ImGui_BeginDisabled(ctx) end
                                    if reaper.ImGui_Selectable(ctx, item.label) then
                                        popupInsertWhere = item.where
                                        popup = "Art"
                                        reaper.ImGui_CloseCurrentPopup(ctx)
                                    end
                                    if not item.possible then reaper.ImGui_EndDisabled(ctx) end
                                end
                            end,
                        },{
                            name = "Duplicate", command = "art.duplicate", func = function() duplicateRows() end, sameLine = false
                        }}

                        if hasFilterMapping then
                            table.insert(editButtonsData, {
                                name = "Add Filter Lane", command = "art.addLane", func = function() addLane() end, sameLine = true
                            })
                            table.insert(editButtonsData, {
                                name = "Articulation <> Lane", command = "art.toggleLane", func = function()  makeArticulationALaneOrNot() end, sameLine = true,
                                tip = "Swap row between being an articulation or lane"
                            })
                        end
                        
                        local rowButtonsData = {{
                        name = "Select all rows", command = "rows.selectAll", sameLine = false, func = function() selectAllRows(true) end,
                        tip = 'Select all rows'
                        },{
                        name = "Move up rows", command = "rows.moveUp", sameLine = false, func = function() moveRowStart(true) end,
                        tip = "Move selected articulations rows up"
                        },{
                        name = "Move down rows", command = "rows.moveDown", sameLine = true, func = function() moveRowStart(false) end,
                        tip = "Move selected articulations rows down"
                        },{
                        name = "Delete rows", command = "rows.delete", sameLine = false, func = function() deleteRowsStart() end,
                        tip = "Deleted selected articulations rows"
                        },{
                        name = "Undo", command = "edit.undo",
                        tip = "Undo last action", sameLine = false,
                        func = function()
                            local t = undo_redo.undo({tableInfo, mapping})
                            tableInfo = t[1]
                            mapping = t[2]
                        end
                        },{
                        name = "Redo", command = "edit.redo",
                        tip = "Redo last action", sameLine = true,
                        func = function()
                            local t = undo_redo.redo({tableInfo, mapping})
                            tableInfo = t[1]
                            mapping = t[2]
                        end
                        }}

                        table.insert(rowButtonsData, 2, importClipboardButton)

                        -- On all three now. What differs is how the region is captured --
                        -- screencapture, Windows' own screen snip, or whichever of the Linux
                        -- tools is installed -- and that is the module's business, not this
                        -- button's. Tesseract is the one thing the user has to install, and
                        -- when it is missing the module says so in the words of the platform
                        -- it is missing from.
                        table.insert(rowButtonsData, 3, {
                            -- Not again while a reading is waited for: its key would start a
                            -- second over the first, which would go on watching unseen.
                            name = "OCR", refocus = true, command = "art.ocr", sameLine = true, func = function() if not ocrJob then run_ocr = true; first_ocr_run = 0 end end,
                            -- On Windows the snip's escape closes the snip only: the popup
                            -- waiting for it takes a second (see drawOcrProgress).
                            tip = 'Read screen text. This is a new experimental feature.\nYou need to install Tesseract; if it is missing, pressing this says how.\n'
                                .. (tostring(reaper.GetOS and reaper.GetOS() or ""):match("^Win")
                                    and '\nTo cancel, press escape twice: once to close the screen snip,\nand once more to stop waiting for it.\n' or '')
                                .. '\nRight-click for what the reading keeps.',
                            -- What the reading keeps. The lines are the module's, not this
                            -- button's: a filter added there is a line here without this
                            -- knowing what it says. Everything is kept unless a filter is
                            -- turned on, so an untouched menu reads the screen as it is.
                            menu = function()
                                reaper.ImGui_TextColored(ctx, colorGrey or 0x777777FF,
                                    "Read from the screen:")
                                ocr_capture.filterMenu(function(label, on)
                                    if popupCheckbox then return popupCheckbox(label, on) end
                                    return reaper.ImGui_Checkbox(ctx, label, on)
                                end, setToolTipFunc)
                            end,
                            })

                        -- The popup it puts up, and the reading it waits for, are drawn
                        -- over the whole window: see drawOcrProgress.


                        -- Both lists are drawn as one grid of columns, each as wide as
                        -- the widest name in it, so the second button of a row begins at
                        -- the same place whichever row it is in -- across the separator in
                        -- the middle as well. See buttonColumnOffsets.
                        local editColumns = buttonColumnOffsets({ editButtonsData, rowButtonsData })
                        local editColumnsX = reaper.ImGui_GetCursorPosX(ctx)

                        createMappingButtonGrid(editButtonsData, hideEditButtons,
                                                editColumns, editColumnsX)

                        if not hideEditButtons then 
                            reaper.ImGui_Separator(ctx) 
                        end

                        createMappingButtonGrid(rowButtonsData, hideEditButtons,
                                                editColumns, editColumnsX)
                        --end

                        --reaper.ImGui_Separator(ctx) 
                        
                        separatorLine("Table") 

                        -- What this section shows: the map as the table it is edited in, or
                        -- the map as one of its surfaces.
                        --
                        -- The surfaces are drawn from the map in hand, not from a script: a
                        -- map being worked on has not been written out and is on no track,
                        -- and that is exactly when the question "how will this read?" comes
                        -- up. Remembered, because somebody laying a map out for the keyboard
                        -- is laying the whole of it out for the keyboard.
                        
                        if not lol or not hideTableButtons then  
                            ------------ INPUTS -------------------
                            
                            --if focusedColumn then reaper.ShowConsoleMsg(mappingType[focusedColumn]  .. "\n") end
                            do
                            reaper.ImGui_BeginGroup(ctx)
                            -- What the options popup offers for the focused column now comes from
                            -- the registry, next to that column's heading, width, editor and
                            -- button. It replaced a chain of 24 branches, the last of which was
                            -- reached only after every earlier name test had failed -- two of them
                            -- substring tests, so the order they sat in mattered and nothing said
                            -- so. Proved branch by branch against a copy of that chain.
                            local function renderNotesHeldToggle(columnName)
                                reaper.ImGui_SameLine(ctx)
                                -- Read off the selection, because that is what pressing it
                                -- changes. Saying "On" because some other articulation holds
                                -- the note would be telling the wrong story.
                                local shown = selectedArticulationsCountKeys
                                if not shown or #shown == 0 then shown = articulationRows() end
                                local isHeld = heldAcross(columnName, shown)

                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), isHeld and 0x22AA2299 or colorTransparent)
                                local buttenName = "Notes Held: " .. (isHeld and "On" or "Off") .. "##mappingsettings"
                                -- Its own key command, which starts out as the key after the
                                -- Note column's five options; the label below is the
                                -- command's, so the two cannot say different keys again.
                                if reaper.ImGui_Button(ctx, buttenName)
                                   or (not iconPickerIsUp and key_commands.released("options.notesHeld")) then
                                    -- The selected articulations, not the whole column: this
                                    -- is the options panel for a selection, and everything
                                    -- else in it acts on exactly that.
                                    local rows = selectedArticulationsCountKeys
                                    if not rows or #rows == 0 then rows = articulationRows() end
                                    local allHeld = heldAcross(columnName, rows)
                                    setHeldOn(columnName, rows, not allHeld)
                                end

                                reaper.ImGui_PopStyleColor(ctx, 1)
                                local heldShortcut = key_commands.shortcutText("options.notesHeld")
                                if heldShortcut then
                                    reaper.ImGui_SameLine(ctx)
                                    reaper.ImGui_TextColored(ctx, 0x777777FF, heldShortcut)
                                end
                            end

                            local function renderSelectionOptions(columnName)
                                local entry = features.find(columnName)
                                local selection = entry and entry.selection
                                if not selection then return end

                                if selection.kind == "options" then
                                    multipleSelectionOptions(columnName, selection.modifiers)
                                    if entry.heldToggle then
                                        renderNotesHeldToggle(columnName)
                                    end
                                elseif selection.kind == "velocity" then
                                    multipleSelectionVelocity(columnName, selection.modifiers)
                                elseif selection.kind == "info" then
                                    if selection.options == "legato" then
                                        multipleSelectionOptionsInfo(columnName, legatoSelection, legatoKeys, legatoInfo)
                                    elseif selection.options == "live" then
                                        multipleSelectionOptionsInfo(columnName, liveArticulationSelection, liveArticulationKeys, liveArticulationInfo)
                                    end
                                elseif selection.kind == "keyboardTriggers" then
                                    multipleSelectionOptionsInfo(selection.label, keyboardTableKeysOrder, nil, nil, true)
                                elseif selection.kind == "uniqueNumber" then
                                    uniqueNumberOption(selection.label, true)
                                elseif selection.kind == "dropDown" then
                                    multipleSelectionOptionsDropDown(selection.label, musicxml.articulations)
                                elseif selection.kind == "autoNumber" then
                                    autoArticulationOption(columnName, selection.label)
                                end
                            end
                            if focusedColumn and mappingType[focusedColumn] 
                                --and (mappingType[focusedColumn] ~= "KT") 
                                --and (mappingType[focusedColumn] ~= "Layer") 
                                then
                                --reaper.ImGui_SameLine(ctx)
                                
                                --
                                
                                -- #selectedArticulationsCountKeys = 0 
                                -- for _,_ in ipairs(selectedArticulations) do #selectedArticulationsCountKeys = #selectedArticulationsCountKeys + 1 end
                                -- if not focusedColumn then focusedColumn = 1 end
                                mappingTypeName = mappingType[focusedColumn]
                                --reaper.ImGui_SetCursorPosY(ctx, artY)
                                renderSelectionOptions(mappingTypeName)
                            
                                if mappingTypeName and features.hasSpacer(mappingTypeName) then
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorTransparent)
                                    reaper.ImGui_Button(ctx,"dummy1")
                                    reaper.ImGui_PopStyleColor(ctx, 4)
                                end
                            else 
                                reaper.ImGui_TextColored(ctx, 0x777777FF, "Fill in options..")
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonActive(), colorTransparent)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorTransparent)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorTransparent)
                                reaper.ImGui_Button(ctx,"dummy1")
                                reaper.ImGui_Button(ctx,"dummy2")
                                reaper.ImGui_PopStyleColor(ctx, 4)
                                --
                            end
                            reaper.ImGui_EndGroup(ctx)
                            end
                        
                
                        
                            tableX, tableY = reaper.ImGui_GetCursorPos(ctx)
                
                            

                            
                            mappingType = mapping_handling.createTableOrderFromUsedMappings(mapping) 
                            
                            columnAmount = #mappingType
                            
                            totalItemAmount = (#tableInfo) * (columnAmount)
                    
                            function waitTimer()
                                if not lastTime or reaper.time_precise() - lastTime > waitTimeBeforeRetrigger then
                                    lastTime = reaper.time_precise()
                                    return true
                                end
                            end
                
                            if reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_DownArrow()) or
                                reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_UpArrow()) or
                                reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_RightArrow()) or
                                reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_LeftArrow()) then
                                lastTime = nil
                            end
                            
                            
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            --------------------------NAVIGATION----------------------------------
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                        
                            local movingRows = cmd and alt
                            if movingRows then
                                reaper.ImGui_SetKeyboardFocusHere(ctx)
                            end
                            
                            if not movingRows then 
                                if (downArrow) or (not popup and not (shift or cmd or alt) and (enter)) or focusNextRow then 
                                    if waitTimer() then
                                        if popupGone or focusNextRow then
                                            if not focusedItem then
                                                setFocus = 1
                                                adjust = -1
                                            else 
                                                if #tableInfo > 1 then
                                                    if ctrl and shift then
                                                        if not focusedColumn then
                                                            setFocus = 0
                                                            adjust = -1
                                                        else
                                                            setFocus = (#tableInfo - 1) * columnAmount + focusedColumn - 1
                                                        end
                                                    else
                                                        if focusedRow == #tableInfo then
                                                            setFocus = focusedColumn
                                                            adjust = -1
                                                        else
                                                            setFocus = math.floor(focusedItem) + columnAmount - 1
                                                            
                                                            -- TODO: Needs more work, to jump to the next thing that's not a lane
                                                            local adjustFocusABit = nil
                                                            
                        
                                                            if mapping_handling.getNoteNumber(mappingType[focusedColumn]) and focusedOnVel then 
                                                                adjust = -1
                                                                setFocus = setFocus + 1
                                                            end
                                                            
                                                            if adjustFocusABit  then
                                                                setFocus = setFocus + (focusedColumn - 1)
                                                            end
                                                            --reaper.ShowConsoleMsg(math.floor((setFocus) / columnAmount) .. " - " .. focusedColumn .. " - " .. tostring(tableInfo[mappingType[focusedColumn]][math.floor((setFocus) / columnAmount) + 1]) .. "\n")
                                                        end
                                                    end
                                                end
                                                focusNextRow = nil
                                            end
                                        else
                                            setFocus = focusedItem and math.floor(focusedItem)
                                            adjust = -1
                                            -- setFocusOnNewMapping = focusBack
                                            popupGone = true
                                        end
                                    end
                                end
                        
                                if upArrow then
                                    if waitTimer() then
                                        if not focusedItem then
                                            setFocus = 1
                                            adjust = -1
                                        else
                                            if #tableInfo > 1 then
                                                if ctrl and shift then
                                                    setFocus = focusedColumn
                                                    adjust = -1
                                                else
                                                    if focusedRow == 1 then 
                                                        setFocus = ((#tableInfo - 1) * columnAmount) + focusedColumn - 1 -- totalItemAmount - columnAmount + focusedItem - 1
                                                        -- setFocus = (columnAmount)-(totalItemAmount%focusedItem) 
                                                        
                                                    else
                                                        setFocus = math.floor(focusedItem) - (columnAmount)
                                                        
                                                        if mapping_handling.getNoteNumber(mappingType[focusedColumn]) and not focusedOnVel then 
                                                            --adjustFocusABit = true 
                                                            adjust = nil
                                                            setFocus = setFocus - 1
                                                        else
                                                            adjust = -1
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end
                            
                            if ctrl and rightArrow then
                                if shift then 
                                    setFocus = focusedRow * columnAmount - 1
                                else
                                    --if not lastTime or reaper.time_precise() - lastTime > 0.2 then
                                    if waitTimer() then
                                        if not focusedItem then
                                            setFocus = 1
                                            adjust = -1
                                        else
                                            if focusedItem == totalItemAmount then
                                                setFocus = 1
                                                adjust = -1
                                            else
                                                setFocus = math.floor(focusedItem)
                                            end
                                        end
                                        lastTime = reaper.time_precise()
                                    end
                                end
                            end
                    
                            if ctrl and leftArrow then
                                if shift then
                                    setFocus = (focusedRow - 1) * columnAmount + 1
                                    adjust = -1
                                else
                                    if waitTimer() then
                                        if not focusedItem then
                                            setFocus = 0
                                            adjust = -1
                                        else
                                            if focusedItem == 1 then
                                                setFocus = totalItemAmount - 1
                                            else
                                                setFocus = math.floor(focusedItem) - 1
                                                adjust = -1
                                            end
                                        end
                                    end
                                end
                            end
                    
                            
                            
                    
                            if (cmd or alt) and enter then
                                toggleSelectArticulationRow = true
                                setFocus = math.floor(focusedItem)
                                adjust = -1
                            end
                    
                            -- this is kind of a hack for the mouse to select toggle select a selected field
                            if cmd and mouseDown then toggleSelectMouse = true end
                    
                            if selectNewArt then
                                if selectSpecificArt then 
                                    setFocus = (selectSpecificArt - 1) * columnAmount
                                    selectSpecificArt = nil
                                else
                                    setFocus = (#tableInfo - 1) * columnAmount
                                end
                                selectNewArt = false
                            end
                    
                            if selectNewArts then
                                if newRowsAmount then
                                    setFocus = (lastRowsAmount) * columnAmount - 1
                                    -- selectedArticulations = {}
                                    -- for k = #tableInfo-1, #tableInfo - newRowsAmount + 2, -1  do
                                    --  selectedArticulations[k] = true
                                    -- end 
                                    selectNewArts = false
                                else
                                    -- setFocus = focusedItem
                                    -- adjust = -1
                                end
                            end
                    
                            -- NOT SURE WHAT THIS WAS USED FOR
                            --[[
                            if cmd and reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_D()) then
                                -- setFocus = 0
                                reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                                -- reaper.ImGui_InputText(ctx,"dummy","",nil)
                                firstRow = firstSelectedArticulation
                                lastRow = firstSelectedArticulation
                                for rowKey, counter in pairs(selectedArticulations) do
                                    for _, mapping in pairs(mappingType) do
                                        if tableInfo[mapping][rowKey] then
                                            -- tableInfo[mapping][rowKey] = nil
                                        end
                                    end
                                    lastRow = rowKey
                                end
                    
                                amountDeleted = lastRow - firstRow + 1
                                for rowAfter = lastRow + 1, #tableInfo do
                                    for _, mapping in pairs(mappingType) do
                                        if tableInfo[mapping][rowAfter] then
                                            tableInfo[mapping][rowAfter - amountDeleted] =
                                                tableInfo[mapping][rowAfter]
                                            tableInfo[mapping][rowAfter] = nil
                                        end
                                    end
                                end
                                -- tableInfo[mappingType[focusedColumn]]  --[[[firstRow] = currentString
                                #tableInfo = #tableInfo - amountDeleted
                            end
                            ]]
                            
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            ----------------------------------------------------------------------
                            function updateItemFocus(row, column, itemNumber, itemOffset)
                                if reaper.ImGui_IsItemFocused(ctx) then
                                    focusedItem = itemNumber + (itemOffset and itemOffset or 0)
                                    focusedRow = row
                                    focusedColumn = column
                                    focusedColumnName = mappingType[focusedColumn]
                                    addRemoveToSelection(focusedRow)
                                    lastSelectedRow = focusedRow
                                    lastSelectedItem = focusedItem  -- probably not used
                                    return true
                                end 
                            end

                            -- The field of a cell that ends with a box, and the two things that
                            -- have to be asked of it there rather than at the end of the cell.
                            --
                            -- Several cells end with something drawn beside their field: the layer's
                            -- colour, the articulation's, the group's, the held box after a note.
                            -- Each of those is an InvisibleButton, which is the LAST item the cell
                            -- submits, and both of ImGui's questions about "the item" then answer
                            -- about the box:
                            --
                            --   IsItemFocused asked after the cell answers for the box, which is
                            --     never focused, so clicking the field did not select the row;
                            --   SetKeyboardFocusHere(-1) asked after the cell hands the focus to the
                            --     box, so arrowing UP into such a cell put the cursor on an invisible
                            --     button: nothing reported itself focused, focusedItem never moved,
                            --     and the arrow looked dead. Arrowing down was never affected,
                            --     because down asks the cell BEFORE the one it is going to and uses
                            --     "the next item", which is that cell's field.
                            --
                            -- Asked here, both answer about the field, whatever is drawn after it.
                            function cellFieldIsHere()
                                cellFieldFocused = reaper.ImGui_IsItemFocused(ctx)
                                -- Only the backwards case: adjust is what says the cell being asked
                                -- for IS this one. Without it setFocus names the cell before the one
                                -- wanted, and that is still answered after the cell, as it was.
                                if setFocus and adjust and setFocus == itemNumber then
                                    reaper.ImGui_SetKeyboardFocusHere(ctx, -1)
                                    adjust = nil
                                    setFocus = nil
                                end
                            end
                            
                            -- What a cell is worth once the typing stops.
                            --
                            -- cleared is what an emptied cell becomes. Without one it stays the empty string,
                            -- which is right for a column where empty means "nothing here" and wrong for one
                            -- that is a number: the value is typed into every selected row and sent as a MIDI
                            -- byte, so an empty string both blanks the selection and arrives at
                            -- StuffMIDIMessage as text.
                            function numberWithinMinMax(stringInput, min, max, cleared)
                                if stringInput and tonumber(stringInput) ~= nil and min and max then 
                                    local newNumber = tonumber(stringInput)
                                    if newNumber < min then
                                        return min
                                    elseif newNumber > max then
                                        return max
                                    else
                                        return newNumber
                                    end
                                elseif not stringInput or stringInput == "" then 
                                    -- This used to read a global named default, which nothing ever set, so
                                    -- every column's answer to this was thrown away and an emptied cell always
                                    -- came back as "". Spelt out rather than folded into an and/or so that a
                                    -- column could say false and still be heard.
                                    if cleared ~= nil then return cleared end
                                    return stringInput
                                else
                                    return stringInput
                                end
                            end
                            
                            
                            
                            -- Whether a row sits on a layer that holds a single articulation -- a toggle.
                            --
                            -- Only such a layer has an off position for a value to follow, which is why a T
                            -- is offered there and nowhere else. mapping_handling.toggleValue is what a T
                            -- comes to; this is where it is allowed.
                            --
                            -- Worked out once a frame and kept, because every cell of every Note and CC
                            -- column asks it and layersFrom walks the whole table to answer.
                            function rowIsOnAToggleLayer(row)
                                if not tableInfo then return false end
                                if toggleLayersAtFrame ~= creatorFrame then
                                    toggleLayersThisFrame = mapping_handling.toggleLayers(
                                        dynamic_layers.layersFrom(tableInfo))
                                    toggleLayersAtFrame = creatorFrame
                                end
                                -- A lane has no layer of its own: it borrows the row above it, which is the
                                -- articulation it filters, so that is the row whose layer this is.
                                local at = tonumber(row)
                                while at and at > 1 and tableInfo[at] and tableInfo[at].isLane do
                                    at = at - 1
                                end
                                local info = at and tableInfo[at]
                                if not info then return false end
                                return toggleLayersThisFrame[tonumber(info.Layer) or 1] == true
                            end

                            -- NOW WE ARE ABLE TO LOOK THROUGH AND ENSURE IT's only one character. It would be great to be able to match it to a string specifically
                            if not reaper.ImGui_ValidatePtr(filterFunctionSingleCharacter, 'ImGui_Function*') then
                                filterFunctionSingleCharacter = reaper.ImGui_CreateFunctionFromEEL([[
                                    strlen(#Buf) > 1 ? ( 
                                        c = str_getchar(#Buf, 1);
                                        str_setchar(#first, 0, c);
                                        InputTextCallback_DeleteChars(0, strlen(#Buf));
                                        InputTextCallback_InsertChars(0, #first);
                                    );
                                    
                                ]])
                                reaper.ImGui_Function_SetValue_String(filterFunctionSingleCharacter, '#allowed', reaper.ImGui_InputTextFlags_CallbackEdit())
                                reaper.ImGui_Attach(ctx, filterFunctionSingleCharacter)
                            end
                            
                            
                            
                            function getArticulationTextFromLane(columnName, row, defaultValue)
                                if not tableInfo[row] then
                                    tableInfo[row] = {}
                                end 
                                local value, mainLane
                                if tableInfo[row].isLane and columnsToNotUseLanes[columnName] then
                                    for r = row, 1, -1 do
                                        if not tableInfo[r].isLane then
                                            value = tableInfo[r][columnName]
                                            mainLane = r
                                            break
                                        end
                                    end
                                else
                                    if tableInfo[row][columnName] then
                                        value = tableInfo[row][columnName]
                                    end
                                end 
                                
                                
                                if not value then 
                                    value = defaultValue and defaultValue or ""
                                end
                                return value, mainLane
                            end
                            
                            function setNewTableValue(row, columnName, newValue)
                                local mainLaneRow = mapping_handling.getMainLaneRow(tableInfo, columnName, row)
                                if mainLaneRow then 
                                    if not tableInfo[mainLaneRow] then tableInfo[row] = {} end
                                    tableInfo[mainLaneRow][columnName] = newValue
                                else
                                    if not tableInfo[row] then tableInfo[row] = {} end
                                    tableInfo[row][columnName] = newValue
                                end
                                undo_redo.commit({tableInfo, mapping})
                            end
                        
                            -- defaultValue is what an empty cell SHOWS; clearedTo is what it BECOMES when
                            -- the user empties it. They are the same thing for a plain number column and not
                            -- for UI Text, whose placeholder is the Position in brackets and must never be
                            -- stored as the text itself.
                            function modifyIncrement(id, columnName, row, column, same, notNumber, min, max, defaultValue, clearedTo)
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue) 
                            
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end
                                
                                -- A CC on a toggle layer can be given a value that follows the toggle,
                                -- written as a T. CharsDecimal would never let the letter through, so it
                                -- comes off and the filter does all the filtering.
                                local takesAToggle = not notNumber
                                    and mapping_handling.columnTakesToggleValue(columnName)
                                    and rowIsOnAToggleLayer(row)
                                local inputFlags = reaper.ImGui_InputTextFlags_AutoSelectAll()
                                if takesAToggle then
                                    inputFlags = inputFlags | reaper.ImGui_InputTextFlags_CallbackEdit()
                                elseif not notNumber then
                                    inputFlags = inputFlags | reaper.ImGui_InputTextFlags_CharsDecimal()
                                end
                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, inputFlags, takesAToggle and filterFunction3CharactersOrToggle or nil) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret and not mainLaneRow then  
                                    stringFix = numberWithinMinMax(stringInput, min, max, clearedTo)
                                    -- A value that follows the toggle is the one letter, in every row of
                                    -- the selection: there is no number in it to count up from, and the
                                    -- same letter is what it would have meant anyway. Anything else that
                                    -- is not a number is nothing -- the filter above keeps it from
                                    -- arriving at all, and this keeps it from being stored if the filter
                                    -- is not there to. An emptied cell comes out of it as nil, which is
                                    -- as empty as the "" it went in as.
                                    local follows = takesAToggle and mapping_handling.isToggleValue(stringFix)
                                    if follows then
                                        stringFix = "T"
                                    elseif takesAToggle and tonumber(stringFix) == nil then
                                        stringFix = nil
                                    end
                                    local counter = notNumber and 1 or 0
                                    -- Emptied: nothing is a value too, and the same one for every row
                                    -- of the selection, as there is nothing to count up from. Counting
                                    -- used to leave the other rows as they were, and the text columns
                                    -- wrote " 1", " 2" and so on into them.
                                    local emptied = stringInput == nil or stringInput == ""

                                    for _, rowKey in ipairs(selectedArticulationsCountKeys) do
                                        if same or follows or emptied or #selectedArticulationsCountKeys == 1 then
                                            setNewTableValue(rowKey, columnName, stringFix)
                                        else
                                            if notNumber then
                                                local newNumber = stringFix .. " " .. math.floor(counter * (modifierSettings and modifierSettings[columnName .. "Increment"] or 1))  
                                                setNewTableValue(rowKey, columnName, newNumber)
                                            else
                                                if stringInput and stringInput ~= "" then 
                                                    newNumber = stringFix + math.floor(modifierSettings[columnName .. "Increment"] * (counter)) 
                                                    newNumber = numberWithinMinMax(newNumber,min,max)  
                                                    setNewTableValue(rowKey, columnName, newNumber)
                                                end
                                            end
                                            if not tableInfo[rowKey].isLane then
                                                counter = counter + 1
                                            end
                                        end
                                    end
                                end
                            end
                            
                            -- A layer's colour follows its number, unless someone has picked one.
                            --
                            -- Stored rather than worked out where it is drawn, because the generated script
                            -- carries layerInfo as it stands and the surfaces read the colour back out of it.
                            -- autoColor marks the ones assigned here, so they keep following the numbering
                            -- while a colour picked in the popup stays where it was put. A colour already
                            -- stored without that mark is left alone: a map written before this cannot say
                            -- which of the two it was, and leaving it is the answer that changes nothing.
                            function layerColorFor(layerNumber)
                                if not layerInfo then layerInfo = {} end
                                local info = layerInfo[layerNumber]
                                if not info then info = {}; layerInfo[layerNumber] = info end
                                if info.color == nil or info.autoColor then
                                    -- The number the colour follows is the set's, not the layer's.
                                    --
                                    -- Type:1 and Type:2 are two faces of one thing and read as one
                                    -- name everywhere, so two colours would be two answers to the
                                    -- same question. Naming a layer into a set therefore changes its
                                    -- colour in the same keystroke, with nothing copied anywhere:
                                    -- the colour is worked out from the lowest face of the set it is
                                    -- now in, so it follows the name by itself.
                                    local from = layerNumber
                                    local joined = dynamic_layers.sameThing(
                                        dynamic_layers.layersFrom(tableInfo), layerNumber, layerDisplayName)
                                    for _, number in ipairs(joined) do
                                        if number < from then from = number end
                                    end
                                    info.color = colors[(from - 1) % 10 + 1]
                                    info.autoColor = true
                                end
                                return info.color
                            end

                            -- Setting a colour sets it for every layer that stands for the same thing.
                            --
                            -- Type:1 and Type:2 are faces of one thing and only one of them is ever on
                            -- show, so two colours would be two answers to the same question. Two
                            -- layers that are simply both called "Dynamics" are the same question
                            -- asked more plainly: see dynamic_layers.sameThing.
                            function setLayerColor(layerNumber, colour)
                                if not layerInfo then layerInfo = {} end
                                local joined = dynamic_layers.sameThing(
                                    dynamic_layers.layersFrom(tableInfo), layerNumber, layerDisplayName)
                                for _, number in ipairs(joined) do
                                    layerInfo[number] = layerInfo[number] or {}
                                    layerInfo[number].color = colour
                                    -- Picked, so it stops following the numbering.
                                    layerInfo[number].autoColor = nil
                                end
                            end

                            -- Takes the colour of the set a layer has just been named into.
                            --
                            -- Two faces of one thing should look like one thing, and picking a colour
                            -- already spreads it across the set. Naming a layer "Type:2" when there is
                            -- a "Type:1" joins that set, so it takes the set's colour there and then,
                            -- as the name is typed, rather than staying whatever it was.
                            function adoptJoinedLayerColor(layerNumber)
                                if not layerInfo then return end
                                local joined = dynamic_layers.sameThing(
                                    dynamic_layers.layersFrom(tableInfo), layerNumber, layerDisplayName)
                                if #joined < 2 then return end
                                -- A colour somebody chose. An automatic one needs no spreading: it
                                -- is worked out from the set, so every face of a set already has
                                -- the same one -- see layerColorFor.
                                for _, number in ipairs(joined) do
                                    local info = layerInfo[number] or layerInfo[tostring(number)]
                                    if number ~= layerNumber and info and info.color and not info.autoColor then
                                        setLayerColor(layerNumber, info.color)
                                        return
                                    end
                                end
                                -- Nobody else chose one, but this layer did: the set takes its
                                -- colour rather than being left with two. A chosen colour is a
                                -- colour somebody meant, and the automatic ones the other faces
                                -- carry are only the numbering showing through.
                                local own = layerInfo[layerNumber] or layerInfo[tostring(layerNumber)]
                                if own and own.color and not own.autoColor then
                                    setLayerColor(layerNumber, own.color)
                                end
                            end

                            -- The eyedropper beside a colour picker. All three platforms have one
                            -- now, but not the same one: macOS puts up a modal panel with a magnifier
                            -- in it, while Windows and Linux follow the pointer until the colour under
                            -- it is clicked. So the module says which shape this is and this serves
                            -- both -- and says why, on the button, where it has neither.
                            function screenColorButton(id, current, take)
                                local picker = require("screen_color")
                                local mode = picker.mode()

                                if not mode then
                                    -- Not a disabled button: ImGui tells nobody that a disabled item is
                                    -- being hovered, and the reason is the only useful thing here.
                                    reaper.ImGui_TextDisabled(ctx, "Pick from screen")
                                    setToolTipFunc(picker.whyNot())
                                    return
                                end

                                if mode == "panel" then
                                    if reaper.ImGui_Button(ctx, "Pick from screen##" .. id) then
                                        local picked = picker.pick(current)
                                        if picked then take(picked) end
                                    end
                                    setToolTipFunc(picker.hint())
                                    return
                                end

                                if picker.active(id) then
                                    if reaper.ImGui_Button(ctx, "Taking a colour...##" .. id) then
                                        picker.cancel()
                                    end
                                    local showing = picker.showing()
                                    if showing then
                                        reaper.ImGui_SameLine(ctx)
                                        local dl = reaper.ImGui_GetWindowDrawList(ctx)
                                        local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                                        reaper.ImGui_Dummy(ctx, 40, 20)
                                        reaper.ImGui_DrawList_AddRectFilled(dl, x, y, x + 40, y + 20,
                                            showing, 3.0)
                                        reaper.ImGui_DrawList_AddRect(dl, x, y, x + 40, y + 20,
                                            0x000000A0, 3.0, 0, 1.0)
                                    end
                                    local picked = picker.frame(ctx)
                                    if picked then take(picked) end
                                else
                                    if reaper.ImGui_Button(ctx, "Pick from screen##" .. id) then
                                        picker.start(id)
                                    end
                                    setToolTipFunc(picker.hint())
                                end
                            end

                            -- What sits behind a layer's colour box: its name, its colour, and on macOS a
                            -- way to take one off the screen. The same from the Mappings table and from
                            -- the Dynamic Layers tab, so a layer is set up the same way wherever it is met.
                            function layerSettingsPopup(id, layerNumber)
                                if not reaper.ImGui_BeginPopup(ctx, "layerSettings" .. id) then
                                    -- Gone from under the eyedropper: there is nothing left to give a
                                    -- colour to, and it would otherwise still be out next time.
                                    require("screen_color").cancelFor(id)
                                    return
                                end
                                reaper.ImGui_PushFont(ctx, font, math.ceil(appSettings.fontSize/100 * 20))
                                reaper.ImGui_Text(ctx, "Layer " .. layerNumber)
                                reaper.ImGui_PopFont(ctx)

                                if not layerInfo then layerInfo = {} end
                                layerInfo[layerNumber] = layerInfo[layerNumber] or {}

                                reaper.ImGui_TextColored(ctx, colorGrey, "Name:")
                                local shown = layerInfo[layerNumber].name or layerNumber
                                local ret, typed = reaper.ImGui_InputText(ctx, "##layerName" .. id, shown,
                                    reaper.ImGui_InputTextFlags_AutoSelectAll())
                                if ret then
                                    layerInfo[layerNumber].name = typed
                                    -- Renamed here too, so the colour follows the set the
                                    -- name puts it in, the same as in the table.
                                    adoptJoinedLayerColor(layerNumber)
                                end

                                -- Two layers with one name are one layer, and that is not worked out
                                -- here. A name is what a layer IS, so the numbering counts the names
                                -- and a name another layer already answers to makes the two of them
                                -- one at the top of the next frame -- see dynamic_layers.renumbering.
                                -- Renaming is therefore only writing the name down, and all that is
                                -- left here is the undo step, which waits for the field to be left so
                                -- that a name is one step rather than one per letter.
                                if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then
                                    undo_redo.commit({tableInfo, mapping})
                                end

                                reaper.ImGui_TextColored(ctx, colorGrey, "Color:")
                                local colour = layerColorFor(layerNumber)
                                screenColorButton(id, colour, function(picked)
                                    setLayerColor(layerNumber, picked)
                                end)

                                local gotColour, col = reaper.ImGui_ColorPicker4(ctx, "##color" .. id, colour,
                                    reaper.ImGui_ColorEditFlags_PickerHueWheel() |
                                    reaper.ImGui_ColorEditFlags_AlphaBar())
                                if gotColour and col then
                                    if col < 0 then col = col + 0x100000000 end
                                    setLayerColor(layerNumber, col)
                                end

                                -- While the eyedropper is out, Esc is its: it puts the eyedropper
                                -- away and leaves the box open, which is where the colour goes.
                                if escape and not require("screen_color").active(id) then
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- Whether the selection is the whole of one layer and nothing else.
                            --
                            -- That is the case where there is nothing to move: the layer itself is what is
                            -- being renamed, so it can be renamed as it is typed.
                            function layerIsWhollySelected(layerNumber, rows)
                                local any = false
                                for r = 1, #(tableInfo or {}) do
                                    local info = tableInfo[r]
                                    if type(info) == "table" and not info.isLane
                                        and info.Title ~= nil and tostring(info.Title):match("%S") then
                                        local number = tonumber(info.Layer) or 1
                                        if number == layerNumber then
                                            any = true
                                            if not rows[r] then return false end
                                        elseif rows[r] then
                                            return false
                                        end
                                    end
                                end
                                return any
                            end

                            -- What a layer answers to in the Mappings table.
                            --
                            -- A layer with no name of its own is shown, and matched, by its number. So a map
                            -- written before layers could be named reads exactly as it did, and typing "2"
                            -- still puts a row in layer 2.
                            -- What a layer is called. The numbering counts the same names -- a layer IS its
                            -- name there -- so both read it out of the one place: dynamic_layers.nameOf.
                            function layerDisplayName(layerNumber)
                                return dynamic_layers.nameOf(layerInfo, layerNumber)
                            end

                            -- The layer a typed name means: the one that already answers to it, or a new one.
                            --
                            -- A new layer is put after the last number in use and renumbered into place
                            -- afterwards, so its number is where it ends up in the table rather than when it
                            -- was made.
                            function layerForName(text)
                                local layers = dynamic_layers.layersFrom(tableInfo)
                                for _, layer in ipairs(layers) do
                                    if layerDisplayName(layer.number) == text then return layer.number end
                                end

                                local highest = 0
                                for _, layer in ipairs(layers) do
                                    if layer.number > highest then highest = layer.number end
                                end
                                for key in pairs(layerInfo or {}) do
                                    local number = tonumber(key)
                                    if number and number > highest then highest = number end
                                end

                                local new = highest + 1
                                if not layerInfo then layerInfo = {} end
                                layerInfo[new] = layerInfo[new] or {}
                                layerInfo[new].name = text
                                -- No colour: it follows the number, and the number is not settled until
                                -- the rows have moved and been renumbered.
                                layerInfo[new].color = nil
                                layerInfo[new].autoColor = nil
                                return new
                            end

                            -- The rows being named, put where the name says, as the name is typed.
                            --
                            -- This used to wait for the field to be left, because resolving a name as it is
                            -- typed starts a layer for every prefix of it. It starts one for the FIRST
                            -- keystroke and no more: the rows move on with the second, the layer they made
                            -- with the first has nothing left in it, and a layer no row mentions is dropped
                            -- by renumber. From there the rows are the whole of their own layer, and
                            -- modifyLayerName renames that layer under them rather than making another.
                            --
                            -- So six rows in "Types", with the first two named "Type", are two layers at the
                            -- "T" and two layers at every letter after it -- the one being named first,
                            -- because its first row comes first, and what is left of "Types" second. Which
                            -- is what the table shows, and what the colours follow, while it is being typed.
                            --
                            -- Nothing is committed here. One name typed is one step to undo, not one step
                            -- per letter, so the commit waits for the field to be left.
                            -- Answers whether anything actually changed. Typing a layer the rows are
                            -- already in changes nothing, and nothing is not a step to undo.
                            function putRowsUnderName(editing, text)
                                local order = editing.order or {}
                                -- Nothing to move. Asking layerForName would start a layer for the
                                -- name and leave it standing with no row in it.
                                if text == "" or #order == 0 then return false end
                                local target = layerForName(text)
                                local counter, changed = 0, false
                                for _, rowKey in ipairs(order) do
                                    local number = target
                                    if modify == "Increment" and #order > 1 then
                                        local step = (modifierSettings and modifierSettings.LayerIncrement) or 1
                                        number = target + math.floor(step * counter)
                                    end
                                    local info = tableInfo[rowKey]
                                    if (tonumber(info and info.Layer) or 1) ~= number then changed = true end
                                    setNewTableValue(rowKey, "Layer", number)
                                    counter = counter + 1
                                end
                                local moved
                                layerInfo, moved = dynamic_layers.renumber(tableInfo, layerInfo)
                                return changed or moved == true
                            end

                            -- The name typed, taken up: either the layer is renamed under its rows, or the
                            -- rows are moved to the layer the name means.
                            --
                            -- Renamed where the rows being named are the whole of their layer. Then there is
                            -- nothing to move, and the layer keeps its number -- which is what everything else
                            -- about it is filed under, so a rename that moved the rows to a new layer would
                            -- lose its colour and its arrangement. A name another layer already answers to
                            -- needs no moving either: a name is one layer, so renaming this one onto that name
                            -- makes the two of them one, and the numbering is what works that out -- see
                            -- dynamic_layers.renumbering.
                            --
                            -- Moved where the rows being named are only part of their layer, which is the one
                            -- case a rename cannot cover: the rest of the layer is not being renamed.
                            function takeUpLayerName(editing, text, layerNumber)
                                if text == "" then return false end
                                if editing.whole then
                                    if not layerInfo then layerInfo = {} end
                                    layerInfo[layerNumber] = layerInfo[layerNumber] or {}
                                    local was = layerInfo[layerNumber].name
                                    layerInfo[layerNumber].name = text
                                    -- The name decides which set the layer is in, so the colour
                                    -- follows it in the same keystroke.
                                    adoptJoinedLayerColor(layerNumber)
                                    local moved
                                    layerInfo, moved = dynamic_layers.renumber(tableInfo, layerInfo)
                                    return was ~= text or moved == true
                                end
                                return putRowsUnderName(editing, text)
                            end

                            -- The Layer cell: the layer's name, not its number.
                            --
                            -- Typing a name another layer already answers to moves the row into that layer;
                            -- typing anything else starts one. A layer that had a single row therefore reads
                            -- as a rename, since the layer it leaves behind has nothing in it and goes. To
                            -- rename a layer that has several rows, use the Name field in the colour popup,
                            -- which renames the layer itself and so every row carrying it.
                            --
                            -- All of it happens as the name is typed -- see putRowsUnderName -- and the one
                            -- thing that waits for the field to be left is the undo step.
                            function modifyLayerName(id, row, column)
                                if not tableInfo[row] then tableInfo[row] = {} end
                                local layerNumber = tonumber(tableInfo[row].Layer) or 1
                                local shown = layerDisplayName(layerNumber)

                                -- Every row the name is going to apply to shows it as it is typed, so a
                                -- selection changes together instead of one cell at a time. Not the cell
                                -- being typed in: while that one is active the field owns what is in it.
                                if layerNameEditing and layerNameEditing.id ~= id
                                    and layerNameEditing.rows[row] then
                                    shown = layerNameEditing.text
                                end

                                local ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, shown,
                                    reaper.ImGui_InputTextFlags_AutoSelectAll())

                                if ret then
                                    -- The rows are read while the name is being typed and kept, not
                                    -- read again when the field is left.
                                    --
                                    -- Arrowing up out of the field moves the selection in the very
                                    -- frame the field is left, and the row above is drawn before this
                                    -- one -- so by the time the field reports itself done the
                                    -- selection is already the single row arrived at, and the name
                                    -- would land on that one alone. Arrowing down looked right only
                                    -- because the rows below are drawn after this one.
                                    local rows = { [row] = true }
                                    local order = {}
                                    local typedRowSelected = false
                                    for _, rowKey in ipairs(selectedArticulationsCountKeys) do
                                        if not tableInfo[rowKey].isLane then
                                            rows[rowKey] = true
                                            order[#order + 1] = rowKey
                                            if rowKey == row then typedRowSelected = true end
                                        end
                                    end
                                    -- The row being typed in shows the name as well, so it is one of
                                    -- the rows it is going to apply to even if it is not selected.
                                    if not typedRowSelected and not tableInfo[row].isLane then
                                        table.insert(order, 1, row)
                                    end
                                    -- Increment is an instruction to put the selected rows in successive
                                    -- layers, so it is a move however much of a layer is selected.
                                    local whole = modify ~= "Increment"
                                        and layerIsWhollySelected(layerNumber, rows)
                                    layerNameEditing = { id = id, text = stringInput, rows = rows,
                                                         order = order, whole = whole }

                                    -- And it is taken up now, letter by letter.
                                    local text = stringInput:match("^%s*(.-)%s*$")
                                    if takeUpLayerName(layerNameEditing, text, layerNumber) then
                                        layerNameEditing.changed = true
                                    end
                                end

                                if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then
                                    local done = layerNameEditing
                                    layerNameEditing = nil
                                    -- Everything the name asked for has already happened, a letter at a
                                    -- time. This is only where it becomes one step to undo: committing
                                    -- per keystroke would put a step in for every letter of the name.
                                    if done and done.changed then
                                        undo_redo.commit({tableInfo, mapping})
                                    end
                                end
                            end

                            function modifyVelocity(id, columnName, row, column, min, max, itemWidth, lane, defaultModifyType)
                                local prefix
                                local modify
                                if not tableInfo[row] then
                                    tableInfo[row] = {}
                                end
                                
    
                                if tableInfo[row][columnName] then
                                    title = tableInfo[row][columnName]
                                else
                                    title = ""
                                end
                                if tableInfo[row] and tableInfo[row][columnName .. "Type"] and tableInfo[row][columnName .. "Type"] ~= "" then
                                    modify = tableInfo[row][columnName .. "Type"]
                                else
                                    modify = defaultModifyType and defaultModifyType or "Fixed"
                                end
                            
                                -- Even Divided reads "=" as well. What it divides is the typing,
                                -- not the values: a number goes into one row and the rest of the
                                -- selection is filled in evenly between the ends, so every row
                                -- ends up with one fixed velocity of its own, the same as Fixed.
                                -- The cell showed nothing at all, which said the velocity was
                                -- unset rather than that it had been worked out.
                                --
                                -- modifyPitchRange below has the same three lines and is left as
                                -- it is: no pitch column offers Even Divided, so the case cannot
                                -- arise there. features.lua is where that is said.
                                if modify == "Fixed" or modify == "Even Divided" then
                                    prefix = "="
                                elseif modify == "Minimum" then
                                    prefix = ">"
                                elseif modify == "Maximum" then
                                    prefix = "<" 
                                end
                            
                                
                                
                                -- add value to both values
                                if modify == "Within" or modify == "Outside" then 
                                    if tableInfo[row][columnName .. "2"] then 
                                        title2 = tableInfo[row][columnName .. "2"]
                                    else
                                        title2 = title 
                                        tableInfo[row][columnName .. "2"] = title2
                                    end 
                                end
                                local _20 = math.ceil(appSettings.fontSize/100 * 20)
                                local _10 = math.ceil(appSettings.fontSize/100 * 10)
                                local _8 = math.ceil(appSettings.fontSize/100 * 8)
                                local _4 = math.ceil(appSettings.fontSize/100 * 4)
                                local _16 = math.ceil(appSettings.fontSize/100 * 16)
                                local _14 = math.ceil(appSettings.fontSize/100 * 14)
                                local _2 = math.ceil(appSettings.fontSize/100 * 2)
                                local callback = max == 127 and filterFunction3Characters or nil
                                
                                if modify == "Within" then -- or modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    updateItemFocus(row, column, itemNumber,0.1) 
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth/2 - _8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _20)
                                    reaper.ImGui_Text(ctx, "<>")
                                    reaper.ImGui_SameLine(ctx, itemWidth/2+_14) 
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _10)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, title2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                elseif modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, "<")
                                    reaper.ImGui_SameLine(ctx, _8)
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _8)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    updateItemFocus(row, column, itemNumber, 0.1)
                                    
                                    --reaper.ImGui_SameLine(ctx,tableSizes.Velocity/2)
                                    --reaper.ImGui_SetNextItemWidth(ctx, 5)
                                    --reaper.ImGui_Text(ctx, "-")
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth-_8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, ">") 
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2 - _2) 
                                    reaper.ImGui_TextColored(ctx, 0x555555FF, "|")
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2) 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, title2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                    
                                else  
                                    reaper.ImGui_SetNextItemWidth(ctx, _10)
                                    reaper.ImGui_Text(ctx, prefix)
                                    reaper.ImGui_SameLine(ctx, _10)
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_CallbackEdit(), callback) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                end
                            
                                if ret then 
                                    local newNumber = numberWithinMinMax(stringInput,min,max)
                                    if modify == "Even Divided" then
                                        -- The same as a CC column set to it: the value typed goes
                                        -- in first, so the ends of the division are read back with
                                        -- this keystroke in them. See evenDivided.
                                        setNewTableValue(row, columnName, newNumber)
                                        spreadEvenlyAcrossSelection(columnName, evenDividedRange(columnName))
                                    else
                                        for rowKey, counter in pairs(selectedArticulations) do  
                                            setNewTableValue(rowKey, columnName, newNumber)
                                        end
                                    end
                                end
                                if ret2 then
                                    local newNumber = numberWithinMinMax(stringInput2,min,max) 
                                    for rowKey, counter in pairs(selectedArticulations) do
                                        setNewTableValue(rowKey, columnName .. "2", newNumber or "") 
                                    end
                                end
                                if modify == "Within" or modify == "Outside" then 
                                    return true
                                end
                            end
                            
                            function parenteseTitleOverlay(column, row, ret, stringInput, title, parenteseTitle, inputX, inputY)
                                if column == focusedColumn and row == focusedRow and parenteseTitle and parenteseTitle ~= "" then
                                    if ret and stringInput then  
                                        if stringInput ~= title then 
                                            if title and tonumber(stringInput) then
                                                local offsetX = reaper.ImGui_CalcTextSize(ctx, title, 0,0)
                                                local stringW, stringH = reaper.ImGui_CalcTextSize(ctx, parenteseTitle, 0,0)
                                                offsetX = offsetX + 8
                                                stringW = stringW + 6
                                                inputY = inputY + 2
                                                --reaper.ImGui_SameLine(ctx, stringSize + 8)
                                                --reaper.ImGui_TextColored(ctx,colorGrey, parenteseTitle)
                                                reaper.ImGui_DrawList_AddRectFilled(draw_list, inputX + offsetX, inputY, inputX + offsetX + stringW, inputY + stringH + 2, theme.overlay, theme.rounding)
                                                reaper.ImGui_DrawList_AddText(draw_list, inputX + offsetX + 2, inputY, theme.text, parenteseTitle)
                                            end
                                        
                                        end
                                    end
                                end
                            end
                            
                            function modifyPitchRange(id, columnName, row, column, min, max, itemWidth, lane, defaultModifyType)
                                local title = getArticulationTextFromLane(columnName, row, defaultValue) 
                                
                                textInputIsFocused = (column == focusedColumn and row == focusedRow)
                                
                                visualTitle = allNoteValuesMap[title] -- Only using sharps 
                                
                                parenteseTitle = ""
                                if not visualTitle then 
                                else
                                    parenteseTitle = "(" .. visualTitle .. ")"
                                end
                                
                                local prefix
                                local modify
                                if not tableInfo[row] then
                                    tableInfo[row] = {}
                                end
                                
                             
                                if tableInfo[row] and tableInfo[row][columnName .. "Type"] and tableInfo[row][columnName .. "Type"] ~= "" then
                                    modify = tableInfo[row][columnName .. "Type"]
                                else
                                    modify = defaultModifyType and defaultModifyType or "Fixed"
                                end
                            
                                if modify == "Fixed" then
                                    prefix = "="
                                elseif modify == "Minimum" then
                                    prefix = ">"
                                elseif modify == "Maximum" then
                                    prefix = "<" 
                                end
                            
                                
                                
                                -- add value to both values
                                if modify == "Within" or modify == "Outside" then 
                                    title2 = getArticulationTextFromLane(columnName .. "2", row, defaultValue)  
                                    visualTitle2 = allNoteValuesMap[title2]
                                    parenteseTitle2 = ""
                                    if not visualTitle2 then 
                                    else
                                        parenteseTitle2 = "(" .. visualTitle2 .. ")"
                                    end
                                end
                                local _20 = math.ceil(appSettings.fontSize/100 * 20)
                                local _10 = math.ceil(appSettings.fontSize/100 * 10)
                                local _8 = math.ceil(appSettings.fontSize/100 * 8)
                                local _4 = math.ceil(appSettings.fontSize/100 * 4)
                                local _16 = math.ceil(appSettings.fontSize/100 * 16)
                                local _14 = math.ceil(appSettings.fontSize/100 * 14)
                                local _2 = math.ceil(appSettings.fontSize/100 * 2)
                                local callback = max == 127 and filterFunction3Characters or nil
                                local input1X, input1Y
                                local input2X, input2Y
                                
                                if modify == "Within" then -- or modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input1X, input1Y = reaper.ImGui_GetItemRectMin(ctx)
                                    updateItemFocus(row, column, itemNumber,0.1) 
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth/2 - _8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _20)
                                    reaper.ImGui_Text(ctx, "<>")
                                    reaper.ImGui_SameLine(ctx, itemWidth/2+_14) 
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _10)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, visualTitle2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input2X, input2Y = reaper.ImGui_GetItemRectMin(ctx)
                                elseif modify == "Outside" then 
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, "<")
                                    reaper.ImGui_SameLine(ctx, _8)
                                    
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2 - _8)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input1X, input1Y = reaper.ImGui_GetItemRectMin(ctx) 
                                    updateItemFocus(row, column, itemNumber, 0.1)
                                    
                                    --reaper.ImGui_SameLine(ctx,tableSizes.Velocity/2)
                                    --reaper.ImGui_SetNextItemWidth(ctx, 5)
                                    --reaper.ImGui_Text(ctx, "-")
                                    
                                    reaper.ImGui_SameLine(ctx,itemWidth-_8)
                                    reaper.ImGui_SetNextItemWidth(ctx, _8)
                                    reaper.ImGui_Text(ctx, ">") 
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2 - _2) 
                                    reaper.ImGui_TextColored(ctx, 0x555555FF, "|")
                                    
                                    reaper.ImGui_SameLine(ctx, itemWidth/2) 
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth/2)
                                    ret2, stringInput2 = reaper.ImGui_InputText(ctx, "##2 - " .. id, visualTitle2, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                    input2X, input2Y = reaper.ImGui_GetItemRectMin(ctx)
                                else  
                                    reaper.ImGui_SetNextItemWidth(ctx, _10)
                                    reaper.ImGui_Text(ctx, prefix)
                                    reaper.ImGui_SameLine(ctx, _10)
                                    reaper.ImGui_SetNextItemWidth(ctx, itemWidth)
                                    ret, stringInput = reaper.ImGui_InputText(ctx, "##1 - " .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                    input1X, input1Y = reaper.ImGui_GetItemRectMin(ctx)
                                end
                                
                                
                                parenteseTitleOverlay(column, row, ret, stringInput, title, parenteseTitle, input1X, input1Y)
                                parenteseTitleOverlay(column, row, ret2, stringInput2, title2, parenteseTitle2, input2X, input2Y)
                            
                                if ret then 
                                    if tonumber(stringInput) ~= nil and
                                        allNoteValuesMap[tonumber(stringInput)] then
                                        startNote = tonumber(stringInput)
                                    elseif noteNameValues[stringInput] then
                                        startNote = tonumber(noteNameValues[stringInput])
                                    else
                                        startNote = nil
                                    end
                                    local newNumber = numberWithinMinMax(startNote,min,max)
                                    for rowKey, counter in pairs(selectedArticulations) do  
                                        setNewTableValue(rowKey, columnName, newNumber)
                                    end
                                end
                                if ret2 then
                                    if tonumber(stringInput2) ~= nil and
                                        allNoteValuesMap[tonumber(stringInput2)] then
                                        startNote2 = tonumber(stringInput2)
                                    elseif noteNameValues[stringInput2] then
                                        startNote2 = tonumber(noteNameValues[stringInput2])
                                    else
                                        startNote2 = nil
                                    end
                                    
                                    local newNumber = numberWithinMinMax(startNote2,min,max) 
                                    for rowKey, counter in pairs(selectedArticulations) do
                                        setNewTableValue(rowKey, columnName .. "2", newNumber or "") 
                                    end
                                end
                                if modify == "Within" or modify == "Outside" then 
                                    return true
                                end
                            end
                            
                            function makeNoteInputFit(input)
                                output = ""
                                if not isNumber(input:sub(1,2)) then 
                                    output = input:sub(1,2):upper()
                                    if not isNumber(input:sub(2,3)) and (input:sub(2,3) == "#" or input:sub(2,3):lower() == "b") then 
                                        output = output .. input:sub(2,3):lower()
                                        output = output .. input:sub(3)
                                    else
                                        output = output .. input:sub(2)
                                    end
                                else
                                    return input
                                end
                                return output 
                            end
                            
                            function modifyNotes(id, columnName, row, column, modify, defaultValue) 
                                local title = getArticulationTextFromLane(columnName, row, defaultValue) 
                                
                                textInputIsFocused = (column == focusedColumn and row == focusedRow)
                                
                                visualTitle = allNoteValuesMap[title] -- Only using sharps
                                velocityValue = visualTitle and visualTitle ~= "" and (tableInfo[row][columnName .. "Velocity"] and tableInfo[row][columnName .. "Velocity"] or 127) or nil
                                
                                
                                parenteseTitle = ""
                                if not visualTitle then 
                                else
                                    parenteseTitle = "(" .. visualTitle .. ")"
                                end
                                
                                -- Half the cell each when velocity is shown; all of it when it is
                                -- not, so a column that is only keyswitches is not half empty.
                                local showsVelocity = mapping_handling.columnShowsVelocity(columnName)
                                local noteWidth = showsVelocity and (tableSizes.Note / 2) or tableSizes.Note
                                reaper.ImGui_SetNextItemWidth(ctx, noteWidth)
                                --if tableInfo[row][columnName .. "Velocity"] then -- and #tableInfo[columnName .. "Velocity"] > 0 then 
                                    --reaper.ImGui_SetNextItemWidth(ctx, velocityValue and tableSizes.Note or tableSizes.Note) 
                                --else
                                --    reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Note)
                                --end
                                

                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                updateItemFocus(row, column, itemNumber, 0.1)
                                
                                if focusedRow == row and focusedColumn == column and reaper.ImGui_IsItemFocused(ctx) then
                                   focusedOnVel = false
                                end
                                
                                --if velocityValue then
                                  if showsVelocity then
                                    if not (column == focusedColumn and row == focusedRow and tonumber(stringInput) ~= nil and parenteseTitle ~= "") then
                                        reaper.ImGui_SameLine(ctx,tableSizes.Note/2 - 6)
                                        reaper.ImGui_SetNextItemWidth(ctx, 20)
                                        reaper.ImGui_TextColored(ctx, colorGrey, "vel:")
                                    end
                                    reaper.ImGui_SameLine(ctx, tableSizes.Note/2+18) 
                                    reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Note/2-18)
                                    -- A keyswitch on a toggle layer can be sent at a velocity that follows
                                    -- the toggle, written as a T. CharsDecimal would never let the letter
                                    -- through, so it comes off and the filter does all the filtering.
                                    local takesAToggle = mapping_handling.columnTakesToggleValue(columnName)
                                        and rowIsOnAToggleLayer(row)
                                    local velocityFlags = reaper.ImGui_InputTextFlags_AutoSelectAll()
                                        | reaper.ImGui_InputTextFlags_CallbackEdit()
                                    if not takesAToggle then
                                        velocityFlags = velocityFlags | reaper.ImGui_InputTextFlags_CharsDecimal()
                                    end
                                    velocityValueRet, velocityValueString = reaper.ImGui_InputText(ctx, "##2 - " .. id, velocityValue, velocityFlags, takesAToggle and filterFunction3CharactersOrToggle or filterFunction3Characters) -- | reaper.ImGui_InputTextFlags_EnterReturnsTrue()) 
                                     
                                    if focusedRow == row and focusedColumn == column and reaper.ImGui_IsItemFocused(ctx) then
                                       focusedOnVel = true 
                                    end
                                    
                                    if visualTitle ~= "" and velocityValue then
                                      --  visualTitle = visualTitle .. " (" .. velocityValue .. ")"
                                    end
                                    if velocityValueRet and velocityValueString then 
                                        local velNumber = velocityValueString and tonumber(velocityValueString)
                                        if velNumber then 
                                            if velNumber < 1 then velNumber = 1 end
                                            if velNumber > 127 then velNumber = 127 end
                                        elseif takesAToggle
                                            and mapping_handling.isToggleValue(velocityValueString) then
                                            -- Stored as the one upper case letter, whichever case was typed.
                                            velNumber = "T"
                                        end
                                        for rowKey, counter in pairs(selectedArticulations) do                                            
                                            setNewTableValue(rowKey, columnName .. "Velocity", velNumber)
                                            --tableInfo[rowKey][columnName .. "Velocity"] = tonumber(velocityValueString)
                                        end
                                    end
                                  end
                                --end
                                
                                if column == focusedColumn and row == focusedRow then
                                    if ret and stringInput then  
                                        if stringInput ~= title then 
                                            if title and tonumber(stringInput) then
                                                local stringSize = reaper.ImGui_CalcTextSize(ctx, stringInput, 0,0)
                                                reaper.ImGui_SameLine(ctx, stringSize + 8)
                                                reaper.ImGui_TextColored(ctx,colorGrey, parenteseTitle)
                                            end
                                        
                                        end
                                    end
                                end
                            
                                if ret then
                                    if tonumber(stringInput) ~= nil and
                                        allNoteValuesMap[tonumber(stringInput)] then
                                        startNote = tonumber(stringInput)
                                    elseif noteNameValues[stringInput] then
                                        startNote = tonumber(noteNameValues[stringInput])
                                    else
                                        startNote = nil
                                    end
                                    if startNote then 
                                        extraCounter = 0
                                        for rowKey, counter in pairs(selectedArticulations) do
                                            if modify == "Same" or not startNote then
                                                noteIndexValue = startNote
                                            elseif modify == "Increment" then
                                                noteIndexValue = startNote + math.floor((counter - 1) * modifierSettings[columnName .. "Increment"])
                                            elseif modify == "Chromatic" then
                                                noteIndexValue = startNote + (counter - 1)
                                            elseif modify == "White Keys" then
                                                noteIndexValue = startNote + (counter - 1) + extraCounter
                                                if allWhiteNoteValuesMap[noteIndexValue] ==
                                                    false then
                                                    extraCounter = extraCounter + 1
                                                    noteIndexValue = noteIndexValue + 1
                                                end
                                            elseif modify == "Black Keys" then
                                                noteIndexValue = startNote + (counter - 1) + extraCounter
                                                while allBlackNoteValuesMap[noteIndexValue] == false do
                                                    extraCounter = extraCounter + 1
                                                    noteIndexValue = noteIndexValue + 1
                                                end
                                            end
                                            if noteIndexValue and noteIndexValue > 127 then
                                                noteIndexValue = 127
                                            end
                                            if noteIndexValue and noteIndexValue < 0 then
                                                noteIndexValue = 0
                                            end
                                            
                                            setNewTableValue(rowKey, columnName, tonumber( noteIndexValue))
                                        end
                                    else
                                        for rowKey, counter in pairs(selectedArticulations) do  
                                            setNewTableValue(rowKey, columnName, nil)
                                        end
                                    end
                                end
                            end
                            
                            -- The cell of a column set to Even Divided.
                            --
                            -- clearedTo is what emptying the field is worth, as in modifyIncrement, and
                            -- emptying it empties the whole selection: there is nothing to divide.
                            --
                            -- The division happens here, when a value is typed into the column, and
                            -- nowhere else. It used to be worked out every frame from globals left
                            -- over from the last keystroke, which is why the column went on dividing
                            -- itself while another one was being edited. Where it runs from and to is
                            -- read back off the column: see evenDividedRange.
                            function evenDivided(id, columnName, row, column, clearedTo)
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue)

                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end
                                local ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title,
                                    reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal())
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end

                                if ret and not mainLaneRow then
                                    local typed = tonumber(numberWithinMinMax(stringInput, 0, 127, clearedTo))
                                    if stringInput == nil or stringInput == "" then
                                        -- Emptied: every row of the selection is emptied, as there is
                                        -- nothing to divide. It used to be left as it was.
                                        local cleared = numberWithinMinMax(stringInput, 0, 127, clearedTo)
                                        local keys = selectedArticulationsCountKeys or {}
                                        if #keys == 0 then keys = { row } end
                                        for _, rowKey in ipairs(keys) do
                                            setNewTableValue(rowKey, columnName, cleared)
                                        end
                                    elseif typed then
                                        -- The value typed goes in first, so the ends of the division
                                        -- are read back with this keystroke in them.
                                        setNewTableValue(row, columnName, typed)
                                        spreadEvenlyAcrossSelection(columnName, evenDividedRange(columnName))
                                    end
                                end
                            end

                            
                            -- Writing a key onto the selection, and the keys after it onto the
                            -- rest of it -- the same as a Stream Deck number is written.
                            --
                            -- Nothing is taken off anybody. Typing a key used to empty the cell of
                            -- whoever had it, which moved a row nobody was looking at and left the
                            -- column saying nothing about what had happened. Two articulations on
                            -- one key are ringed red instead, as two on one Stream Deck button
                            -- are, and the heading's menu sorts them out.
                            function setKeyboardTrigger(columnName, startKey)
                                local from = startKey and keyboardTableKeys[startKey]
                                local counter = 0
                                for _, rowKey in ipairs(selectedArticulationsCountKeys) do
                                    if not tableInfo[rowKey].isLane then
                                        if from then
                                            -- The keyboard has as many keys as it has. Typing a
                                            -- key near the end of it with more articulations
                                            -- selected than there are keys left runs off the end,
                                            -- and there is no key for those rows -- so they keep
                                            -- whatever they had rather than being emptied.
                                            local addKey = keyboardTableKeysOrder[from + counter]
                                            if addKey then
                                                setNewTableValue(rowKey, columnName, addKey)
                                                counter = counter + 1
                                            end
                                        else
                                            setNewTableValue(rowKey, columnName, "")
                                        end
                                    end
                                end
                            end

                            function modifyKeyboardTrigger(id, columnName, row, column)
                                if not keyboardTriggerTitles then keyboardTriggerTitles = {} end
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue)
                                
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end 
                                
                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsUppercase() | reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunctionSingleCharacter) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret and (not lastInput or lastInput ~= stringInput) then
                                    if keyboardTableKeys[stringInput] then
                                        setKeyboardTrigger(columnName, stringInput)
                                    elseif stringInput == "" or stringInput == " " then
                                        setKeyboardTrigger(columnName, nil)
                                    end

                                    lastInput = stringInput
                                end
                            end
                            
                            -- Which of the four note lengths an articulation is for: 1 for
                            -- the shortest, 4 for the longest.
                            --
                            -- A number already on another articulation is taken off it,
                            -- rather than moved along to the next free one the way a Stream
                            -- Deck index or a keyboard key is: there are four numbers here
                            -- and no next free one to move to, and two articulations holding
                            -- one number would leave the script choosing between them.
                            function setAutoArticulationNumber(columnName, number)
                                -- Worked out for every selected row first, then written:
                                -- taking a number off whoever held it must not take it off a
                                -- row that is about to be given it.
                                local writing = {}
                                local counter = 0
                                for _, rowKey in ipairs(selectedArticulationsCountKeys) do
                                    if not tableInfo[rowKey].isLane then
                                        local addKey = number and (number + counter)
                                        -- More rows selected than there are kinds: the ones
                                        -- past the last keep whatever they had, the way a
                                        -- keyboard trigger run off the end of the keyboard
                                        -- leaves the rows it has no key for.
                                        if not addKey or addKey <= auto_articulation.KINDS then
                                            writing[rowKey] = addKey or false
                                            counter = counter + 1
                                        end
                                    end
                                end
                                for rowKey, addKey in pairs(writing) do
                                    if addKey then
                                        local holders = auto_articulation.heldBy(
                                            tableInfo, addKey, rowKey, rowIsAnArticulation)
                                        for _, held in ipairs(holders) do
                                            if writing[held] == nil then
                                                setNewTableValue(held, columnName, nil)
                                            end
                                        end
                                    end
                                end
                                for rowKey, addKey in pairs(writing) do
                                    setNewTableValue(rowKey, columnName, addKey or nil)
                                end
                            end

                            function modifyAutoArticulation(id, columnName, row, column)
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row)

                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end

                                local ret2, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title,
                                    reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_AutoSelectAll())

                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end

                                if ret2 and not mainLaneRow then
                                    local num = tonumber(stringInput)
                                    num = num and math.floor(num)
                                    -- Anything that is not one of the four empties the cell
                                    -- rather than being kept: a number the script has no
                                    -- length for would never be reached.
                                    if not num or num < 1 or num > auto_articulation.KINDS then
                                        num = nil
                                    end
                                    setAutoArticulationNumber(columnName, num)
                                end
                                return title
                            end

                            function setUniqueNumberTrigger(columnName, number)
                                local usedNumbers = {}

                                if number then 
                                    if number > 0 then 
                                        local counter = 0
                                        for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                            addKey = number + counter
                                            if not tableInfo[rowKey].isLane then
                                                usedNumbers[addKey] = true  
                                                counter = counter + 1
                                            end
                                        end
                                        
                                        for rowKey = 1, #tableInfo do
                                            if usedNumbers[tableInfo[rowKey][columnName]] then 
                                                setNewTableValue(rowKey, columnName, nil)
                                            end
                                        end
                                    end

                                    for rowKey = 1, #tableInfo do
                                        if tableInfo[rowKey][columnName] then 
                                            usedNumbers[tableInfo[rowKey][columnName]] = true
                                        end
                                    end
                                
                                    
                                    local counter = 0
                                    for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                        if not tableInfo[rowKey].isLane then  
                                            addKey = (number and number > 0) and number+counter or 0
                                            setNewTableValue(rowKey, columnName, addKey)
                                            if number then 
                                                usedNumbers[addKey] = true
                                            end
                                            counter = counter + 1
                                        end
                                    end
                                end

                                -- fill up the rest that are missing.
                                for rowKey, art in ipairs(tableInfo) do 
                                    if not tableInfo[rowKey].isLane and not tableInfo[rowKey][columnName] then                                          
                                        for rk = 1, #tableInfo do
                                            if not usedNumbers[rk] then                                                 
                                                setNewTableValue(rowKey, columnName, rk)
                                                usedNumbers[rk] = true
                                                break
                                            end
                                        end                                        
                                    end
                                end
                            end

                            function getConflicts(columnName, row, number)
                                for rowKey = 1, #tableInfo do
                                    if rowKey ~= row and tableInfo[rowKey][columnName] == number then 
                                        return true
                                    end
                                end
                                return false
                            end

                            function getUsed(columnName)
                                local used = {}
                                for rowKey = 1, #tableInfo do
                                    if tableInfo[rowKey][columnName] then 
                                        if used[tableInfo[rowKey][columnName]] then                                     
                                            used[tableInfo[rowKey][columnName]] = used[tableInfo[rowKey][columnName]] + 1
                                        else 
                                            used[tableInfo[rowKey][columnName]] = 1
                                        end
                                    end
                                end
                                return used
                            end

                            function setNumberTrigger(columnName, number)
                                local counter = 0
                                for _, rowKey in ipairs(selectedArticulationsCountKeys) do 
                                    if not tableInfo[rowKey].isLane then  
                                        addKey = (number and number > 0) and number+counter
                                        setNewTableValue(rowKey, columnName, addKey)
                                        counter = counter + 1
                                    end
                                end
                            end

                            function modifyUniqueNumberTrigger(id, columnName, row, column)
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row)
                                
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end 
                                
                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_AutoSelectAll()) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret then 
                                    local num = stringInput
                                    if (tonumber(stringInput) and tonumber(stringInput) > 0) then
                                        num = tonumber(stringInput)
                                    else
                                        num = nil
                                    end
                                    
                                    --if (not lastInput or lastInput ~= stringInput) then

                                    setNumberTrigger(columnName, num) 
                                    
                                    --lastInput = stringInput                                    
                                end
                                return title
                            end
                            
                            -- One cell's editor, chosen by what the registry says about the column.
                            --
                            -- This replaced a chain of twenty-one branches that each named a column and
                            -- called one of the functions above with its own numbers. The numbers live in
                            -- features.lua now, beside everything else about that column.
                            --
                            -- streamdeckClashes is passed in rather than read: it is worked out in
                            -- the row loop, which is below this, so a function defined here cannot
                            -- see it as an upvalue -- it would read as a global and be nothing, and
                            -- the ring would quietly never be drawn.
                            function renderCellEditor(id, columnName, row, column, streamdeckClashes, keyboardClashes)
                                local entry = features.find(columnName)
                                local editor = entry and entry.editor
                                if not editor then return false end
                            
                                -- Numbered columns share one width, under the family name.
                                local size = tableSizes[entry.family or entry.key]
                                -- A Note field gives up the room its "H" box is drawn in, the way
                                -- the Title field gives up the room for its colour box -- but only
                                -- in a column that asks for the box.
                                local showsHeld = entry.heldToggle and tableInfo[row]
                                    and not tableInfo[row].isLane
                                    and mapping_handling.columnShowsHeld(columnName)
                                if showsHeld then
                                    size = size - heldBoxSpace()
                                end
                                if editor.width == "set" then reaper.ImGui_SetNextItemWidth(ctx, size) end
                            
                                local kind = editor.kind
                                if kind == "increment" then
                                    if editor.evenDivided then
                                        if modify == "Increment" then
                                            modifyIncrement(id, columnName, row, column, false, false, editor.min, editor.max, nil, editor.default)
                                        elseif modify == "Even Divided" then
                                            evenDivided(id, columnName, row, column, editor.default)
                                        else -- same or default
                                            modifyIncrement(id, columnName, row, column, true, false, editor.min, editor.max, nil, editor.default)
                                        end
                                    elseif editor.text then
                                        local position = tableInfo[row].Position
                                        local defaultText = (position and position ~= "" and position ~= "Any")
                                            and ("(" .. position .. ")") or ""
                                        modifyIncrement(id, columnName, row, column, true, true, nil, nil, defaultText)
                                    elseif editor.sameOnly then
                                        if modify == "Same" then
                                            modifyIncrement(id, columnName, row, column, true, false, editor.min, editor.max)
                                        end
                                    else
                                        if modify == "Same" then
                                            modifyIncrement(id, columnName, row, column, true, false, editor.min, editor.max, editor.default, editor.default)
                                        elseif modify == "Increment" then
                                            modifyIncrement(id, columnName, row, column, false, false, editor.min, editor.max, editor.default, editor.default)
                                        end
                                    end
                            
                                elseif kind == "velocity" or kind == "pitchRange" then
                                    local startX, startY = reaper.ImGui_GetCursorScreenPos(ctx)
                                    if kind == "velocity" then
                                        modifyVelocity(id, columnName, row, column, editor.min, editor.max, size)
                                    else
                                        modifyPitchRange(id, columnName, row, column, editor.min, editor.max, size)
                                    end
                                    -- A type the column no longer offers, still on a row saved
                                    -- with it: Outside, on Velocity or Pitch. The script leaves
                                    -- the cell out, so it is ringed, round both of its fields.
                                    local saved = tableInfo[row] and tableInfo[row][columnName .. "Type"]
                                    if saved and saved ~= "" and not features.offersModifier(columnName, saved) then
                                        local _, y2 = reaper.ImGui_GetItemRectMax(ctx)
                                        reaper.ImGui_DrawList_AddRect(draw_list, startX, startY, startX + size, y2, colorRed, nil, nil, 2)
                                        setToolTipFunc(saved .. " is not a type " .. columnName .. " has any more, so the\n" ..
                                            "script leaves this cell out. Choose another under\n" ..
                                            "\"Options for " .. columnName .. "\".")
                                    end

                                elseif kind == "notes" then
                                    modifyNotes(id, columnName, row, column, modify)
                                    -- A lane borrows the row above it, so it has no note of its
                                    -- own to hold, and a column that does not ask for the box
                                    -- does not get one.
                                    if showsHeld then
                                        heldBoxForRow(id, columnName, row)
                                    end
                            
                                elseif kind == "exact" then
                                    if editor.options == "legato" then
                                        modifyExact(id, columnName, row, column, legatoSelection, legatoKeys)
                                        -- A Position on a row with no lanes under it lets only
                                        -- notes in that position have the row; there is no row
                                        -- for the rest. Allowed, and sometimes meant, so ringed
                                        -- in orange rather than red, with what it does.
                                        if mapping_handling.positionAlone(tableInfo, row) then
                                            local x, y = reaper.ImGui_GetItemRectMin(ctx)
                                            local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
                                            reaper.ImGui_DrawList_AddRect(draw_list, x, y, x2, y2, colorOrange, nil, nil, 2)
                                            setToolTipFunc("Only notes in this position get this row's settings:\n" ..
                                                "its Delay, Transpose, Velocity and the rest. A note in\n" ..
                                                "any other position still gets the articulation's\n" ..
                                                "keyswitches, and nothing else.\n\n" ..
                                                "Add a lane under this row to give those notes\n" ..
                                                "settings of their own.")
                                        end
                                    elseif editor.options == "live" then
                                        modifyExact(id, columnName, row, column, liveArticulationSelection, liveArticulationKeys)
                                    end
                            
                                elseif kind == "exactFromTable" then
                                    modifyExactFromTable(id, columnName, row, column, getArrayOfSubarray(musicxml.articulations, "name"))

                                elseif kind == "icon" then
                                    modifyIcon(id, columnName, row, column, size)
                            
                                elseif kind == "keyboardTrigger" then
                                    modifyKeyboardTrigger(id, columnName, row, column)
                                    -- Two articulations on one key: only the first is
                                    -- played, so the later of them is ringed. Articulations
                                    -- on joined layers are never shown together, so sharing
                                    -- a key there is not a clash and is not ringed.
                                    if keyboardClashes and keyboardClashes[row] then
                                        local x, y = reaper.ImGui_GetItemRectMin(ctx)
                                        local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
                                        reaper.ImGui_DrawList_AddRect(draw_list, x, y, x2, y2, colorRed, nil, nil, 2)
                                        setToolTipFunc("Another articulation above this one is already on this\n" ..
                                            "key, so only that one will be played.\n" ..
                                            "Click the KT heading to sort the keys out.")
                                    end
                            
                                elseif kind == "autoNumber" then
                                    modifyAutoArticulation(id, columnName, row, column)
                                    -- What the number stands for, which the number itself
                                    -- does not say: four means nothing until it is read as
                                    -- the longest of the four.
                                    local said = tableInfo[row] and tonumber(tableInfo[row][columnName])
                                    local label = said and auto_articulation.LABELS[said]
                                    if label then
                                        setToolTipFunc(label .. "\n\n"
                                            .. "Which of the four note lengths this articulation is for,\n"
                                            .. "1 shortest to 4 longest. Click the AA heading for the\n"
                                            .. "lengths themselves.")
                                    end

                                elseif kind == "uniqueNumber" then
                                    modifyUniqueNumberTrigger(id, columnName, row, column)
                                    -- Two articulations on one button: only the first shows,
                                    -- so the later of them is ringed. Articulations on joined
                                    -- layers are never on screen together, so sharing a
                                    -- button there is not a clash and is not ringed.
                                    if streamdeckClashes and streamdeckClashes[row] then
                                        local x, y = reaper.ImGui_GetItemRectMin(ctx)
                                        local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
                                        reaper.ImGui_DrawList_AddRect(draw_list, x, y, x2, y2, colorRed, nil, nil, 2)
                                        setToolTipFunc("Another articulation above this one is already on this\n" ..
                                            "Stream Deck button, so only that one will show.\n" ..
                                            "Click the Streamdeck heading to sort the numbers out.")
                                    end
                                end
                                return true
                            end

                            function modifyExact(id, columnName, row, column, selections, keys, storeAsBoolean)
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue)
                                if storeAsBoolean then
                                    title = (title == true) and keys[1] or ""
                                end

                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end


                                local ret2, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_CharsUppercase() | reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunctionSingleCharacter) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())

                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end

                                if ret2 then
                                    for i, key in ipairs(keys) do
                                        if stringInput == key then
                                            local name = selections[i]
                                            for rowKey, counter in pairs(selectedArticulations) do
                                                setNewTableValue(rowKey, columnName, storeAsBoolean and true or name)
                                            end
                                            if column == focusedColumn and row == focusedRow then
                                                local width = reaper.ImGui_CalcTextSize(ctx, key,0,0)
                                                reaper.ImGui_SameLine(ctx, width+4)
                                                reaper.ImGui_Text(ctx, name:sub(2))
                                            end
                                        elseif stringInput == "" then
                                            for rowKey, counter in pairs(selectedArticulations) do
                                                setNewTableValue(rowKey, columnName, storeAsBoolean and nil or "")
                                            end
                                        end
                                    end
                                end
                                --[[
                                for i, key in ipairs(keys) do
                                    if tableInfo[row][columnName] == key then
                                        name = selections[i]
                                        local width = reaper.ImGui_CalcTextSize(ctx, key,0,0)
                                        reaper.ImGui_SameLine(ctx, width+4)
                                        reaper.ImGui_Text(ctx, name:sub(2))
                                    end
                                end]]
                            end
                            
                            function modifyExactFromTable(id, columnName, row, column, keys) 
                                
                                local title, mainLaneRow = getArticulationTextFromLane(columnName, row, defaultValue)
                                
                                if mainLaneRow then reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), colorGrey) end
                                
                                local ret2, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, title, reaper.ImGui_InputTextFlags_AutoSelectAll()) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                
                                if mainLaneRow then reaper.ImGui_PopStyleColor(ctx) end
                                
                                if ret2 then
                                    if stringInput == "" then
                                        for rowKey, counter in pairs(selectedArticulations) do
                                            setNewTableValue(rowKey, columnName, nil)
                                            --tableInfo[row][columnName] = ""
                                        end
                                    else
                                        local matching
                                        local moreMatches
                                        for i, key in ipairs(keys) do
                                            if key:sub(0, #stringInput):lower() == stringInput:lower() then      
                                                if matching then 
                                                    moreMatches = true
                                                else
                                                    matching = key 
                                                end
                                            end
                                        end
                                        
                                        if matching and column == focusedColumn and row == focusedRow then
                                            local width = reaper.ImGui_CalcTextSize(ctx, stringInput,0,0)
                                            reaper.ImGui_SameLine(ctx, width+4)
                                            reaper.ImGui_Text(ctx, matching:sub(#stringInput + 1))
                                        end
                                        
                                        if matching and enterDown then
                                            tableInfo[row][columnName] = matching
                                            
                                            for r, val in pairs(tableInfo[row]) do
                                                if val == matching then --and row ~= r then
                                                    setNewTableValue(row, columnName, nil)
                                                    --tableInfo[row][r] = nil
                                                end
                                            end
                                        end
                                    
                                    
                                        for i, key in ipairs(keys) do
                                            if stringInput:lower() == key:lower() and (not moreMatches or (not moreMatches and enter)) then 
                                                --tableInfo[row][columnName] = key
                                                setNewTableValue(row, columnName, key)
                                                if not moreMatches then 
                                                    for k, val in pairs(tableInfo[row]) do
                                                        if val == matching then -- and row ~= k then
                                                            setNewTableValue(row, columnName, nil)
                                                            --tableInfo[row][r] = nil
                                                        end
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                                --[[
                                for i, key in ipairs(keys) do
                                    if tableInfo[row][columnName] == key then
                                        name = selections[i]
                                        local width = reaper.ImGui_CalcTextSize(ctx, key,0,0)
                                        reaper.ImGui_SameLine(ctx, width+4)
                                        reaper.ImGui_Text(ctx, name:sub(2))
                                    end
                                end]]
                            end

                            -- A field in a heading's menu, with a background behind it.
                            --
                            -- A popup paints no frame behind an input by itself, so a field in
                            -- one reads as text that happens to be there rather than as
                            -- something to type in. Same colours as the tickboxes below, so a
                            -- menu that has both looks like one thing.
                            function pushPopupFieldColors()
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(),
                                    colorPopupCheckbox)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgHovered(),
                                    colorPopupCheckboxHovered)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgActive(),
                                    colorPopupCheckboxActive)
                            end

                            function popPopupFieldColors()
                                reaper.ImGui_PopStyleColor(ctx, 3)
                            end

                            -- A tickbox in a heading's menu, with a background behind the box.
                            --
                            -- Every menu that has one uses this, so a tickbox looks the same in
                            -- all of them. See colorPopupCheckbox for why the box needs one.
                            function popupCheckbox(label, value)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(),
                                    colorPopupCheckbox)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgHovered(),
                                    colorPopupCheckboxHovered)
                                reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBgActive(),
                                    colorPopupCheckboxActive)
                                local pressed, now = reaper.ImGui_Checkbox(ctx, label, value)
                                reaper.ImGui_PopStyleColor(ctx, 3)
                                return pressed, now
                            end

                            -- Emptying a whole column.
                            --
                            -- The heading is the only place that can act on the whole column at
                            -- once, which is what this needs. The companion values go with it: a
                            -- velocity left behind where the note it belonged to has gone is a value
                            -- nothing in the table can see and the script would still send, and the
                            -- same goes for a filter's second value and its type.
                            local function clearWholeColumn(column_name)
                                undo_redo.commit({tableInfo, mapping})
                                for row = 1, #(tableInfo or {}) do
                                    if type(tableInfo[row]) == "table" then
                                        tableInfo[row][column_name] = nil
                                        tableInfo[row][column_name .. "Velocity"] = nil
                                        tableInfo[row][column_name .. "Held"] = nil
                                        tableInfo[row][column_name .. "2"] = nil
                                        tableInfo[row][column_name .. "Type"] = nil
                                    end
                                end
                                undo_redo.commit({tableInfo, mapping})
                            end

                            -- "Clear all", which every heading's menu ends with, so it is in the
                            -- same place on every column.
                            --
                            -- afterOthers draws the rule above it. A menu holding nothing else has
                            -- nothing to be separated from.
                            local function clearAllItem(column_name, afterOthers)
                                if afterOthers then reaper.ImGui_Separator(ctx) end
                                if reaper.ImGui_Selectable(ctx, "Clear all##clearAll" .. column_name) then
                                    clearWholeColumn(column_name)
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                if column_name == "Title" then
                                    -- Emptying the names empties the map: a row with no title is
                                    -- not an articulation, so the script would be written with
                                    -- none. Undo is one step away, but it is worth saying first.
                                    setToolTipFunc("Takes the name off every articulation.\n\n" ..
                                        "A row with no name is not an articulation, so this empties\n" ..
                                        "the map. Undo puts it back.")
                                else
                                    setToolTipFunc("Empties this column on every articulation.\n" ..
                                        "Undo puts it back.")
                                end
                            end

                            -- Naming a Note or CC column.
                            --
                            -- "CC11" says which controller the value goes out on and nothing about
                            -- what it is for in this instrument, which is the whole reason for this:
                            -- a map with eight CC columns is unreadable until they are named.
                            --
                            -- The name given is kept in columnNames and written into the map. The
                            -- column's own name is never lost -- it is the hint behind the field and
                            -- what Reset puts back -- because it is still what the column IS, and
                            -- what everything other than the heading calls it.
                            --
                            -- The name is given as it is typed. Okay and Cancel answered a question
                            -- the popup stopped asking once it did: the heading behind it changes
                            -- under the typing, so there is nothing left to confirm, and nothing
                            -- that has not happened yet to take back.
                            function columnRenamePopup(column_name)
                                if not reaper.ImGui_BeginPopup(ctx, "renameColumn" .. column_name) then
                                    return
                                end
                                local original = mapping_handling.getDefaultColumnName(column_name)

                                reaper.ImGui_TextColored(ctx, colorGrey, "Name for " .. original .. ":")

                                -- Putting the column back, beside the name it puts back and only
                                -- while there is one to put back. It is the one thing in here that
                                -- is not typing, so it is the one button left.
                                if columnNames and columnNames[column_name] ~= nil then
                                    reaper.ImGui_SameLine(ctx)
                                    if reaper.ImGui_SmallButton(ctx, "Reset##" .. column_name) then
                                        columnNames[column_name] = nil
                                        columnRenameText = ""
                                        undo_redo.commit({tableInfo, mapping})
                                    end
                                    setToolTipFunc("Puts the column back to " .. original .. ".")
                                end

                                if columnRenameOpening then
                                    reaper.ImGui_SetKeyboardFocusHere(ctx)
                                    columnRenameOpening = false
                                end
                                reaper.ImGui_SetNextItemWidth(ctx, math.ceil(appSettings.fontSize / 100 * 200))
                                -- The original behind the field rather than in it: typing over a
                                -- filled field means clearing it first, and the hint says what the
                                -- column goes back to if this is left empty.
                                local typed, text = reaper.ImGui_InputTextWithHint(ctx,
                                    "##renameColumn" .. column_name, original, columnRenameText or "")
                                if text ~= nil then columnRenameText = text end

                                -- What was typed, not what was trimmed off it: trimming the field
                                -- itself would eat the space between two words as it was typed.
                                if typed then
                                    columnNames = columnNames or {}
                                    local given = tostring(columnRenameText or ""):match("^%s*(.-)%s*$")
                                    -- Nothing, or the name it already had, is not a name of its own:
                                    -- stored either way, the map would carry a name that changes
                                    -- nothing and would stop following the registry if that changed.
                                    if given == "" or given == original then
                                        columnNames[column_name] = nil
                                    else
                                        columnNames[column_name] = given
                                    end
                                end
                                -- One step for the whole of the typing, once it is over.
                                if reaper.ImGui_IsItemDeactivatedAfterEdit(ctx) then
                                    undo_redo.commit({tableInfo, mapping})
                                end

                                -- What else a Note column shows. Only Note: a CC column holds one
                                -- value and there is nothing to hold down.
                                if features.find(column_name) and features.find(column_name).heldToggle then
                                    reaper.ImGui_Separator(ctx)
                                    columnOptions = columnOptions or {}
                                    columnOptions[column_name] = columnOptions[column_name] or {}
                                    local options = columnOptions[column_name]

                                    local showsVelocity = mapping_handling.columnShowsVelocity(column_name)
                                    if popupCheckbox("Velocity##" .. column_name, showsVelocity) then
                                        options.velocity = not showsVelocity
                                        if options.velocity then
                                            -- back to being shown, and nothing was kept
                                            options.velocity = nil
                                        else
                                            -- Off means every note in the column goes out at 127,
                                            -- so the values are taken away rather than left behind
                                            -- where they cannot be seen and would still be used.
                                            for r = 1, #(tableInfo or {}) do
                                                if type(tableInfo[r]) == "table" then
                                                    tableInfo[r][column_name .. "Velocity"] = nil
                                                end
                                            end
                                        end
                                        undo_redo.commit({tableInfo, mapping})
                                    end
                                    setToolTipFunc("Off, every note in this column goes out at 127,\n" ..
                                        "and the velocities already set are cleared.")

                                    local showsHeld = mapping_handling.columnShowsHeld(column_name)
                                    if popupCheckbox("Held on individual articulations##" .. column_name, showsHeld) then
                                        options.held = (not showsHeld) or nil
                                        undo_redo.commit({tableInfo, mapping})
                                    end
                                    setToolTipFunc("Shows a box after each note, for holding the keyswitch\n" ..
                                        "down on some articulations and not others.\n\n" ..
                                        "The Held button in the heading holds the whole column\n" ..
                                        "at once, and is there whether this is on or not.")
                                    reaper.ImGui_Separator(ctx)
                                end

                                -- Last, as it is in every other heading's menu, so it is in the
                                -- same place on every column.
                                clearAllItem(column_name, true)

                                -- Enter and Escape both mean done: the name is already given, so
                                -- there is nothing for them to mean apart.
                                if escape
                                   or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter())
                                   or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadEnter()) then
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end

                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- Holding a note: the keyswitch is left down rather than released
                            -- straight after. It is kept per row, under the column's own name
                            -- with "Held" after it, and three things set it -- the box in the
                            -- cell, the heading, and cmd+6 -- so they share these.

                            -- The room kept after a Note field for the box that follows it.
                            function heldBoxSpace()
                                local cellPadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                                return 20 + math.ceil((cellPadX or 4) * 2)
                            end

                            -- Every row that could hold this note: lanes and empty lines cannot,
                            -- so neither the heading nor cmd+6 should be setting anything on them.
-- What a layer is called. Layers joined by their names -- "Type:1" and "Type:2" -- are
-- two faces of one thing, and that is read off the name, so everything that asks about
-- joined layers has to ask the same question of the same names.
function layerNameOf(number)
    return dynamic_layers.storedName(layerInfo, number)
end

                            function articulationRows()
                                local rows = {}
                                for row = 1, #(tableInfo or {}) do
                                    if rowIsAnArticulation(row) then rows[#rows + 1] = row end
                                end
                                return rows
                            end

                            -- Whether every one of the given rows holds it, and whether any does.
                            function heldAcross(columnName, rows)
                                local any, all = false, #rows > 0
                                for _, row in ipairs(rows) do
                                    if tableInfo[row] and tableInfo[row][columnName .. "Held"] then
                                        any = true
                                    else
                                        all = false
                                    end
                                end
                                return all, any
                            end

                            function setHeldOn(columnName, rows, held)
                                for _, row in ipairs(rows) do
                                    if type(tableInfo[row]) == "table" then
                                        tableInfo[row][columnName .. "Held"] = held or nil
                                    end
                                end
                                undo_redo.commit({tableInfo, mapping})
                            end

                            -- The box after a Note value. White while the note is held, grey
                            -- while it is not, so a column can be read down at a glance.
                            function heldBoxForRow(id, columnName, row)
                                -- The note beside it is the cell's field: asked before this
                                -- takes the cursor, and given the focus when an arrow asks for
                                -- the cell. See cellFieldIsHere.
                                cellFieldIsHere()

                                local _, fieldHeight = reaper.ImGui_GetItemRectSize(ctx)
                                reaper.ImGui_SameLine(ctx, 0, 0)
                                -- An item, not a drawn rectangle with a hand-rolled hit test: it
                                -- claims the space the column is sized for, and ImGui is what
                                -- decides whether it is hovered.
                                reaper.ImGui_InvisibleButton(ctx, "##held" .. id, 20, fieldHeight)
                                local bx, by = reaper.ImGui_GetItemRectMin(ctx)
                                local bx2, by2 = reaper.ImGui_GetItemRectMax(ctx)

                                local held = tableInfo[row] and tableInfo[row][columnName .. "Held"]
                                local size = 16
                                local left = bx2 - size
                                local top = by + math.floor((by2 - by - size) / 2)
                                local color = held and colorWhite or colorGrey
                                reaper.ImGui_DrawList_AddRect(draw_list, left, top,
                                    left + size, top + size, color, 3)
                                local letterW, letterH = reaper.ImGui_CalcTextSize(ctx, "H", 0, 0)
                                reaper.ImGui_DrawList_AddText(draw_list,
                                    left + (size - letterW) / 2, top + (size - letterH) / 2,
                                    color, "H")

                                if reaper.ImGui_IsItemHovered(ctx) then
                                    setToolTipFunc("Held: the keyswitch stays down instead of being\n" ..
                                        "released straight after it is sent.\n" ..
                                        "Sets every selected articulation at once.")
                                end
                                if reaper.ImGui_IsItemClicked(ctx) then
                                    -- The selection when this row is in it, as everything else
                                    -- that acts on a cell does.
                                    setHeldOn(columnName, iconRowsFor(row), not held)
                                end
                            end


                            -- A heading with nothing else to offer still opens a menu, so every
                            -- column can be emptied from the same place.
                            function columnHeadingMenu(column_name)
                                if not reaper.ImGui_BeginPopup(ctx, "columnHeadingMenu" .. column_name) then
                                    return
                                end

                                -- The Group heading also settles what a group IS: something
                                -- the surfaces lay the articulations out by, or a word put
                                -- in front of every articulation's name and sent as part of
                                -- the notation data.
                                --
                                -- The same tick as the one on the Instrument settings tab,
                                -- and the same value -- there is one setting, with two ways
                                -- in. Offered here as well because the heading is where you
                                -- are when the question comes up: you have just given a
                                -- group a name and the names have grown.
                                if column_name == "Group" then
                                    local pressed, now = popupCheckbox("Only use Groups visually",
                                        instrumentSettings.onlyUseGroupsVisually)
                                    if pressed then
                                        instrumentSettings.onlyUseGroupsVisually = now
                                    end
                                    setToolTipFunc("The surfaces draw a group together, under its own heading and\n" ..
                                        "in its own colour, and nothing is added to the articulation.\n" ..
                                        "Off, the group's name goes in front of every articulation in\n" ..
                                        "it, and into the notation data with it.\n\n" ..
                                        "The same setting as 'Only use Groups visually and not in note\n" ..
                                        "names' on the Instrument settings tab.")
                                end

                                clearAllItem(column_name, column_name == "Group")
                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- What the Icon heading offers: fill the column in, or empty it.
                            -- Writing a set of new indexes onto the table, as one undoable step.
                            local function applyStreamdeckIndexes(changed)
                                if not changed or next(changed) == nil then return false end
                                undo_redo.commit({tableInfo, mapping})
                                for row, index in pairs(changed) do
                                    if type(tableInfo[row]) == "table" then
                                        tableInfo[row].SD = index
                                    end
                                end
                                undo_redo.commit({tableInfo, mapping})
                                return true
                            end

                            -- The Streamdeck heading's menu.
                            --
                            -- The heading is the only place that can act on the whole column at
                            -- once, which is what both of these need: a number is only wrong
                            -- relative to the others, and filling the gaps means knowing where
                            -- they all are.
                            function streamdeckColumnMenu()
                                if not reaper.ImGui_BeginPopup(ctx, "streamdeckColumnMenu") then return end

                                local _, clashCount = unique_slots.conflicts(
                                    tableInfo, layerNameOf, rowIsAnArticulation)
                                local missing = unique_slots.missingCount(tableInfo, rowIsAnArticulation)

                                -- Greyed rather than hidden, so the menu says the same things in
                                -- the same places whether there is anything to do or not.
                                reaper.ImGui_BeginDisabled(ctx, clashCount == 0)
                                if reaper.ImGui_Selectable(ctx, clashCount > 0
                                        and ("Resolve conflicts (" .. clashCount .. ")")
                                        or "Resolve conflicts") then
                                    applyStreamdeckIndexes(unique_slots.resolve(
                                        tableInfo, layerNameOf, rowIsAnArticulation))
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc(clashCount > 0
                                    and ("Two articulations on one button means only the first shows.\n" ..
                                        "Going from the top down, each one that is in the way takes\n" ..
                                        "the next free number, and whatever was on that number moves\n" ..
                                        "up in its turn.\n\n" ..
                                        "Articulations on joined layers are never shown together, so\n" ..
                                        "they are left sharing.")
                                    or "Every articulation is on a button of its own.")

                                reaper.ImGui_BeginDisabled(ctx, missing == 0)
                                if reaper.ImGui_Selectable(ctx, missing > 0
                                        and ("Add missing indexes (" .. missing .. ")")
                                        or "Add missing indexes") then
                                    applyStreamdeckIndexes(unique_slots.fillMissing(
                                        tableInfo, layerNameOf, rowIsAnArticulation))
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc(missing > 0
                                    and ("Gives a number to every articulation that has none, from\n" ..
                                        "the top down, using the lowest one that is free.\n\n" ..
                                        "Articulations on joined layers are given the same number,\n" ..
                                        "since they are never shown together.")
                                    or "Every articulation already has a number.")

                                clearAllItem("SD", true)

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- The same, for the keyboard keys. Written onto the KT column, and
                            -- asking unique_slots about the keys rather than the numbers.
                            local function applyKeyboardTriggers(changed)
                                if not changed or next(changed) == nil then return false end
                                undo_redo.commit({tableInfo, mapping})
                                for row, key in pairs(changed) do
                                    if type(tableInfo[row]) == "table" then
                                        tableInfo[row].KT = key
                                    end
                                end
                                undo_redo.commit({tableInfo, mapping})
                                return true
                            end

                            -- Writing a whole column of keys at once, as auto fill does.
                            --
                            -- Every articulation is written, not only the ones that got a key:
                            -- one the keyboard ran out before is left without rather than keeping
                            -- the key it happened to have, which by then is a key something else
                            -- has been given.
                            local function applyKeyboardFill(given)
                                undo_redo.commit({tableInfo, mapping})
                                for _, row in ipairs(articulationRows()) do
                                    setNewTableValue(row, "KT", given[row])
                                end
                                undo_redo.commit({tableInfo, mapping})
                            end

                            -- The articulations as keyboard_fill wants them: in table order, each
                            -- with the joined set it is in and the layer it is on.
                            --
                            -- The set is the lowest face of it, so two faces of one set answer the
                            -- same thing and share a block of keys -- see keyboard_fill. It is the
                            -- same question layerColorFor asks, and the same answer.
                            local function keyboardFillItems()
                                local layers = dynamic_layers.layersFrom(tableInfo)
                                local setOf = {}
                                local items = {}
                                for _, row in ipairs(articulationRows()) do
                                    local layer = tonumber(tableInfo[row].Layer) or 1
                                    if not setOf[layer] then
                                        local lowest = layer
                                        for _, number in ipairs(dynamic_layers.connected(
                                                layers, layer, layerDisplayName)) do
                                            if number < lowest then lowest = number end
                                        end
                                        setOf[layer] = lowest
                                    end
                                    items[#items + 1] =
                                        { row = row, set = setOf[layer], layer = layer }
                                end
                                return items
                            end

                            -- The Keyboard Trigger heading's menu.
                            --
                            -- The same two things the Stream Deck heading offers, for the same
                            -- reasons: a key is only wrong relative to the others, and filling the
                            -- gaps means knowing where they all are. The one difference is that
                            -- keys run out, which both of these say when it happens.
                            function keyboardTriggerColumnMenu()
                                if not reaper.ImGui_BeginPopup(ctx, "keyboardTriggerColumnMenu") then return end

                                local _, clashCount = unique_slots.conflicts(
                                    tableInfo, layerNameOf, rowIsAnArticulation, keyboardSlots)
                                local missing = unique_slots.missingCount(
                                    tableInfo, rowIsAnArticulation, keyboardSlots)

                                reaper.ImGui_BeginDisabled(ctx, clashCount == 0)
                                if reaper.ImGui_Selectable(ctx, clashCount > 0
                                        and ("Resolve conflicts (" .. clashCount .. ")")
                                        or "Resolve conflicts") then
                                    applyKeyboardTriggers(unique_slots.resolve(
                                        tableInfo, layerNameOf, rowIsAnArticulation, keyboardSlots))
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc(clashCount > 0
                                    and ("Two articulations on one key means only the first is played.\n" ..
                                        "Going from the top down, each one that is in the way takes\n" ..
                                        "the next free key, and whatever was on that key moves along\n" ..
                                        "in its turn.\n\n" ..
                                        "Articulations on joined layers are never shown together, so\n" ..
                                        "they are left sharing a key.")
                                    or "Every articulation is on a key of its own.")

                                reaper.ImGui_BeginDisabled(ctx, missing == 0)
                                if reaper.ImGui_Selectable(ctx, missing > 0
                                        and ("Add missing keys (" .. missing .. ")")
                                        or "Add missing keys") then
                                    applyKeyboardTriggers(unique_slots.fillMissing(
                                        tableInfo, layerNameOf, rowIsAnArticulation, keyboardSlots))
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc(missing > 0
                                    and ("Gives a key to every articulation that has none, from the\n" ..
                                        "top down, using the first one that is free.\n\n" ..
                                        "Articulations on joined layers are given the same key, since\n" ..
                                        "they are never shown together.\n\n" ..
                                        "The keyboard has as many keys as it has: once they run out,\n" ..
                                        "the articulations after that are left without one.")
                                    or "Every articulation already has a key.")

                                -- Laying the whole column out, rather than filling in its gaps.
                                --
                                -- Two ways round, because which one reads as a shape depends on
                                -- how the keyboard is thought about: across the rows as they are
                                -- written, or down the columns as they sit under one finger.
                                reaper.ImGui_Separator(ctx)

                                local enough = #articulationRows() > 0
                                reaper.ImGui_BeginDisabled(ctx, not enough)
                                if reaper.ImGui_Selectable(ctx, "Auto fill horizontally") then
                                    applyKeyboardFill(keyboard_fill.horizontal(
                                        keyboardTableRows, keyboardFillItems()))
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc("Writes the whole column, across the rows of keys as\n" ..
                                    "they are written: 1 2 3 along the top, then Q W E.\n\n" ..
                                    "Each layer starts on a row of its own, so the layers stay\n" ..
                                    "at the left rather than running on from where the one\n" ..
                                    "before it stopped. Joined layers share their keys.")

                                reaper.ImGui_BeginDisabled(ctx, not enough)
                                if reaper.ImGui_Selectable(ctx, "Auto fill vertically") then
                                    applyKeyboardFill(keyboard_fill.vertical(
                                        keyboardTableRows, keyboardFillItems()))
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc("Writes the whole column, down the keys as they sit\n" ..
                                    "under one finger: 1 Q A Z, then 2 W S X.\n\n" ..
                                    "Each layer starts at the top of a column of its own.\n" ..
                                    "Joined layers share their keys.")

                                clearAllItem("KT", true)

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            function iconColumnMenu()
                                if not reaper.ImGui_BeginPopup(ctx, "iconColumnMenu") then return end

                                if reaper.ImGui_Selectable(ctx, "Auto fill") then
                                    undo_redo.commit({tableInfo, mapping})
                                    for row = 1, #(tableInfo or {}) do
                                        if rowIsAnArticulation(row) then
                                            tableInfo[row].Icon = articulation_icons.guess(
                                                tableInfo[row].Title, tableInfo[row].Group)
                                        end
                                    end
                                    undo_redo.commit({tableInfo, mapping})
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                setToolTipFunc("Guesses an icon for every articulation from its name,\n" ..
                                    "and its group where the name says nothing.\n" ..
                                    "Replaces icons already chosen. Undo puts them back.")

                                -- The same two, for the rows picked out rather than for the
                                -- whole column. A column mostly filled by hand has a few rows
                                -- in it worth a guess, and filling all of them to reach those
                                -- few and undoing the rest is not a way of working.
                                local chosenRows = selectedArticulationsCountKeys or {}
                                reaper.ImGui_BeginDisabled(ctx, #chosenRows == 0)
                                if reaper.ImGui_Selectable(ctx, "Auto fill for selected") then
                                    undo_redo.commit({tableInfo, mapping})
                                    for _, row in ipairs(chosenRows) do
                                        if rowIsAnArticulation(row) then
                                            tableInfo[row].Icon = articulation_icons.guess(
                                                tableInfo[row].Title, tableInfo[row].Group)
                                        end
                                    end
                                    undo_redo.commit({tableInfo, mapping})
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc("The same guess, for the articulations picked out\n" ..
                                    "rather than for the whole column.\n" ..
                                    "Replaces icons already chosen. Undo puts them back.")

                                reaper.ImGui_BeginDisabled(ctx, #chosenRows == 0)
                                if reaper.ImGui_Selectable(ctx, "Clear selected") then
                                    undo_redo.commit({tableInfo, mapping})
                                    for _, row in ipairs(chosenRows) do
                                        if rowIsAnArticulation(row) then
                                            setNewTableValue(row, "Icon", nil)
                                        end
                                    end
                                    undo_redo.commit({tableInfo, mapping})
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                reaper.ImGui_EndDisabled(ctx)
                                setToolTipFunc("Takes the icon off the articulations picked out.\n" ..
                                    "Undo puts them back.")

                                -- This was "Remove all", which is what every other heading
                                -- now calls "Clear all". One name for one thing.
                                clearAllItem("Icon", true)

                                -- The same way in the picker offers, offered from the heading
                                -- as well: somebody who already knows the icon they want is not
                                -- here is not going to open a picker to go and draw it.
                                reaper.ImGui_Separator(ctx)
                                if reaper.ImGui_Selectable(ctx, "Open user icon folder") then
                                    local userFolder = articulation_icons.prepareUserFolder()
                                    if userFolder then
                                        file_handling.openFolderInExplorer(userFolder)
                                        -- Walked again straight away rather than within the
                                        -- second the picker usually waits: somebody who went to
                                        -- the folder went there to put something in it.
                                        articulation_icons.rescan()
                                    end
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                setToolTipFunc("Open the folder for your own icons in "
                                    .. file_handling.fileManagerName() .. "."
                                    .. "\n\nA PNG dropped in there, or in any folder inside it,"
                                    .. "\nis offered by its file name."
                                    .. "\nHow to draw one is in the note in the folder.")

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- Finding what the Delay column should say, by playing each
                            -- articulation and timing what comes out.
                            --
                            -- Dev only for now -- the probe is not part of the package yet --
                            -- so the heading behaves as every other heading does without it.
                            --
                            -- The articulations are read out of the table here rather than
                            -- inside delay_measure, because what counts as an articulation
                            -- and where its Position filter lives are this window's business.
                            -- The rows the selection means: those picked out, or where none
                            -- are, the row the table's focus is on. A row clicked into is drawn
                            -- selected without being picked out -- the list of picked rows is
                            -- empty then -- and measuring "the selected" greyed out for it:
                            -- Trill WT on the Emotional Violin, clicked and then measured, was
                            -- never measured at all.
                            local function delaySelectedRows()
                                local rows = selectedArticulationsCountKeys or {}
                                if #rows == 0 and focusedRow and selectedArticulations
                                   and selectedArticulations[focusedRow] then
                                    return { focusedRow }
                                end
                                return rows
                            end

                            local function delayRowsToMeasure(onlySelected)
                                local chosen = {}
                                if onlySelected then
                                    for _, row in ipairs(delaySelectedRows()) do
                                        chosen[row] = true
                                    end
                                end
                                -- Where each articulation sits in the script: its layer, and
                                -- its place in that layer. Worked out by the generator's own
                                -- layering, because that is how the script numbers them -- a
                                -- number counted down the table matched only on a map whose
                                -- rows are in layer order. A row with no place is a live
                                -- articulation, which nothing selects, so it is not measured.
                                --
                                -- Lanes as well: each has a delay of its own. A lane is reached
                                -- by selecting its articulation and playing notes that only it
                                -- takes, so it comes with the articulation's place and the rows
                                -- it is chosen among -- see delay_measure.placesFor. It is
                                -- measured when it is picked out itself, or when the
                                -- articulation it belongs to is.
                                local layers, _, mappingUsed =
                                    export.getArticulationsLayersFromTbl(tableInfo, mapping)
                                local places = delay_measure.placesFor(layers, mappingUsed)
                                local rows = {}
                                for row = 1, #(tableInfo or {}) do
                                    local place = places[row]
                                    local info = tableInfo[row]
                                    local isLane = info and info.isLane
                                    local picked = not onlySelected or chosen[row]
                                        or (isLane and place and place.parent and chosen[place.parent])
                                    if place and picked and (isLane or rowIsAnArticulation(row)) then
                                        local title = info.Title
                                        if isLane then
                                            local parent = place.parent and tableInfo[place.parent]
                                            title = tostring(parent and parent.Title or "?")
                                                .. " lane " .. tostring(place.lane or "")
                                        end
                                        rows[#rows + 1] = {
                                            row = row,
                                            layer = place.layer,
                                            slot = place.slot,
                                            lane = place.lane,
                                            title = title,
                                            -- The row's own word, and a lane with none is
                                            -- what its articulation is.
                                            position = (info.Position and info.Position ~= "")
                                                and info.Position or place.position,
                                            art = place.art,
                                            group = place.group,
                                            at = place.at,
                                        }
                                    end
                                end
                                return rows
                            end

                            -- `asked` is which kinds the Delay heading's entry measures -- see
                            -- delay_measure.kindsToMeasure; nil measures what each row's
                            -- Position names.
                            -- Each articulation selected through the script in turn, played, and
                            -- its answer written into its row.
                            local function startDelayMeasurement(rows, asked)
                                if not delay_measure then return end
                                local started, why = delay_measure.begin({
                                    track = reaper.GetSelectedTrack(0, 0),
                                    rows = rows, mode = "switch",
                                    mapName = mapName,
                                    settings = appSettings.delayMeasure,
                                    kinds = asked,
                                })
                                delayMeasureSaid = started and "Measuring..." or why
                                delayMeasureAnswers = nil
                                -- Not begun: said where it will be seen, the menu it was asked
                                -- from closing as it is.
                                if not started then
                                    delayMeasureNotice = { text = "Could not start measuring: " .. tostring(why) .. "." }
                                end
                            end

                            -- The instrument the notes are played on, picked the way an icon
                            -- is: the search has the keyboard when it opens, the arrows walk
                            -- the list, enter takes what they are on, and typing goes back to
                            -- the search. The custom range is always first.
                            local function delayInstrumentPicker()
                                if not reaper.ImGui_BeginPopup(ctx, "delayInstrumentPicker") then return end
                                -- The table's own shortcuts are held off while it is up, as
                                -- they are for the icon picker: the letters are the search's.
                                iconPickerDrawing = true
                                delayInstrumentPickerUp = true

                                appSettings.delayMeasure = appSettings.delayMeasure or {}
                                local store = appSettings.delayMeasure
                                local current = store.instrument or delay_measure.custom
                                instrumentSearch = instrumentSearch or ""
                                local searchHadKeyboard = instrumentSearchActive
                                instrumentSearchActive = nil

                                if reaper.ImGui_IsWindowAppearing(ctx) then
                                    instrumentSearch = ""
                                    instrumentPickerFocus = "search"
                                    instrumentPickAt = nil
                                end

                                local found = delay_measure.findInstruments(instrumentSearch)
                                if not instrumentPickAt then
                                    -- It opens on the instrument already chosen.
                                    instrumentPickAt = 1
                                    for i, one in ipairs(found) do
                                        if one.name == current then instrumentPickAt = i end
                                    end
                                    instrumentPickScroll = true
                                end
                                instrumentPickAt = math.max(1, math.min(instrumentPickAt, #found))

                                -- Up and down walk the list whatever has the keyboard, and take
                                -- it off the search: "done typing, now picking". Round the ends.
                                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_DownArrow()) then
                                    instrumentPickAt = instrumentPickAt % #found + 1
                                    instrumentPickerFocus = "sink"
                                    instrumentPickScroll = true
                                elseif reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_UpArrow()) then
                                    instrumentPickAt = (instrumentPickAt - 2) % #found + 1
                                    instrumentPickerFocus = "sink"
                                    instrumentPickScroll = true
                                end

                                -- Typing goes back to the search, wherever the keyboard was --
                                -- by hand, as in the icon picker, because the frame a letter
                                -- arrives in is the frame before the box has the keyboard. The
                                -- pick moves to the first instrument that matches.
                                local function backToSearch()
                                    instrumentPickerFocus = "search"
                                    instrumentPickAt = 2
                                    instrumentPickScroll = true
                                    instrumentClearSelection = 2
                                end
                                if not searchHadKeyboard then
                                    local held = reaper.ImGui_GetKeyMods(ctx) ~= 0
                                    for index = 0, 15 do
                                        local got, char = reaper.ImGui_GetInputQueueCharacter(ctx, index)
                                        if not got then break end
                                        if not held and char > 32 and char < 127 then
                                            instrumentSearch = instrumentSearch .. string.char(char)
                                            backToSearch()
                                        end
                                    end
                                    if not held and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Backspace())
                                       and instrumentSearch ~= "" then
                                        instrumentSearch = dropLastCharacter(instrumentSearch)
                                        backToSearch()
                                    end
                                end

                                reaper.ImGui_SetNextItemWidth(ctx, math.ceil(appSettings.fontSize / 100 * 220))
                                if instrumentPickerFocus == "search" then
                                    reaper.ImGui_SetKeyboardFocusHere(ctx)
                                    instrumentPickerFocus = nil
                                end
                                local searchCallback = nil
                                if instrumentClearSelection and instrumentClearSelection > 0 then
                                    instrumentClearSelection = instrumentClearSelection - 1
                                    if not reaper.ImGui_ValidatePtr(iconKeepTyped, "ImGui_Function*") then
                                        iconKeepTyped = reaper.ImGui_CreateFunctionFromEEL(
                                            "InputTextCallback_ClearSelection();")
                                        reaper.ImGui_Attach(ctx, iconKeepTyped)
                                    end
                                    searchCallback = iconKeepTyped
                                end
                                if pushPopupFieldColors then pushPopupFieldColors() end
                                local typed, text = reaper.ImGui_InputTextWithHint(ctx, "##instrumentSearch",
                                    "Search", instrumentSearch,
                                    searchCallback and reaper.ImGui_InputTextFlags_CallbackAlways() or nil,
                                    searchCallback)
                                if popPopupFieldColors then popPopupFieldColors() end
                                if reaper.ImGui_IsItemActive(ctx) then instrumentSearchActive = true end
                                if typed then
                                    instrumentSearch = text
                                    found = delay_measure.findInstruments(instrumentSearch)
                                    -- The first match is the pick, so a few letters and enter
                                    -- is the quick way through. The custom range is always
                                    -- first, so the first match is the one after it.
                                    instrumentPickAt = (#found > 1 and instrumentSearch ~= "") and 2 or 1
                                    instrumentPickScroll = true
                                end

                                -- Somewhere for the keyboard to go while the arrows have it.
                                reaper.ImGui_SameLine(ctx)
                                if instrumentPickerFocus == "sink" then
                                    reaper.ImGui_SetKeyboardFocusHere(ctx)
                                    instrumentPickerFocus = nil
                                end
                                reaper.ImGui_InvisibleButton(ctx, "##instrumentFocusSink", 1, 1)

                                -- Picking writes the instrument's range into From and To, to be
                                -- changed there; the custom range keeps the one showing.
                                local function choose(one)
                                    delay_measure.pickInstrument(store, one.name)
                                    saveAppSettings()
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end

                                local name = delay_measure.noteName
                                local scale = appSettings.fontSize / 100
                                local lineHeight = reaper.ImGui_GetTextLineHeightWithSpacing(ctx)
                                local listHeight = math.ceil(math.min(#found, 14) * lineHeight + 8)
                                local chosenNow
                                if reaper.ImGui_BeginChild(ctx, "delayInstrumentList",
                                    math.ceil(scale * 340), listHeight) then
                                    for i, one in ipairs(found) do
                                        local picked = i == instrumentPickAt
                                        if reaper.ImGui_Selectable(ctx, one.name .. "##delayInstrument" .. i, picked) then
                                            chosenNow = one
                                        end
                                        if picked and instrumentPickScroll then
                                            reaper.ImGui_SetScrollHereY(ctx, 0.5)
                                            instrumentPickScroll = false
                                        end
                                        reaper.ImGui_SameLine(ctx, math.ceil(scale * 150))
                                        if one.custom then
                                            reaper.ImGui_TextDisabled(ctx, name(store.rangeLow or 60) ..
                                                " - " .. name(store.rangeHigh or 72))
                                        else
                                            -- The range picking it starts out with.
                                            local from, to = delay_measure.instrumentRange(one)
                                            reaper.ImGui_TextDisabled(ctx, string.format("%-10s  %s - %s",
                                                one.family, name(from), name(to)))
                                        end
                                    end
                                    reaper.ImGui_EndChild(ctx)
                                end

                                local accept = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter())
                                             or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadEnter())
                                if chosenNow then
                                    choose(chosenNow)
                                elseif accept and found[instrumentPickAt] then
                                    choose(found[instrumentPickAt])
                                end

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- What the Delay heading offers. How it is measured first, in a
                            -- submenu named for the instrument and the range it is set to: the
                            -- thing most worth checking before anything is measured. Then what to
                            -- measure -- the selected articulations or all of them, as their
                            -- first note, with legato, or with repeats and legato as well. Then
                            -- the last measurement: how it went, its recordings, and how
                            -- sensitive its reading is. Last, emptying the column.
                            function delayColumnMenu()
                                if not reaper.ImGui_BeginPopup(ctx, "delayColumnMenu") then return end
                                delayInstrumentPickerUp = false

                                if delay_measure then
                                    local busy = delay_measure.running()
                                    local chosenRows = delaySelectedRows()
                                    local kind = delay_measure.kind

                                    delayMeasureSettingsMenu()

                                    reaper.ImGui_SeparatorText(ctx, "Measure delay on")
                                    local measures = {
                                        { label = "first note", kinds = { kind.first },
                                          tip = "Its attack: the first note of a phrase. A row that takes\n" ..
                                                "only legato or repeated notes is left out." },
                                        { label = "first+legato", kinds = { kind.first, kind.legato },
                                          tip = "Its attack, and a legato phrase, each note moving on\n" ..
                                                "from the one before. A row that takes only repeated\n" ..
                                                "notes is left out." },
                                        { label = "first+repeat+legato",
                                          kinds = { kind.first, kind.repeated, kind.legato },
                                          tip = "Its attack, a legato phrase, and a note struck again on\n" ..
                                                "the same pitch." },
                                    }
                                    local lanesTip = "A row with a Position filter is measured as what it takes.\n" ..
                                        "An articulation with no lanes of its own, filtering on\n" ..
                                        "nothing but velocity, is given lanes where its delays differ\n" ..
                                        "by more than the settings' threshold: one for its legato,\n" ..
                                        "its repeats, a band of velocities. Show recordings and\n" ..
                                        "adjust capture changes them."
                                    local function measureItem(onlySelected, which)
                                        local label = (onlySelected and "Selected articulations " or "All articulations ")
                                            .. which.label
                                        reaper.ImGui_BeginDisabled(ctx, busy or (onlySelected and #chosenRows == 0))
                                        if reaper.ImGui_Selectable(ctx, label) then
                                            startDelayMeasurement(delayRowsToMeasure(onlySelected), which.kinds)
                                            reaper.ImGui_CloseCurrentPopup(ctx)
                                        end
                                        reaper.ImGui_EndDisabled(ctx)
                                        if onlySelected then
                                            setToolTipFunc("Plays each articulation picked out and times what comes\n" ..
                                                "out of the track, writing the answer into this column.\n\n" ..
                                                which.tip .. "\n\n" .. lanesTip .. "\n\n" ..
                                                "The transport has to be stopped: the articulation script\n" ..
                                                "times the notes by the edit cursor, which is moved for it\n" ..
                                                "and put back afterwards.")
                                        else
                                            setToolTipFunc("The same, for every articulation and lane in the map.\n\n" ..
                                                which.tip .. "\n\n" ..
                                                "The articulation script goes on the track if it is not there\n" ..
                                                "already, and comes off again afterwards along with the probes.")
                                        end
                                    end
                                    for _, which in ipairs(measures) do measureItem(true, which) end
                                    for _, which in ipairs(measures) do measureItem(false, which) end

                                    reaper.ImGui_Separator(ctx)
                                    if busy then
                                        local state = delay_measure.state() or {}
                                        reaper.ImGui_TextDisabled(ctx, string.format("Measuring %d of %d%s",
                                            state.at or 0, state.of or 0,
                                            state.title and (" -- " .. tostring(state.title)) or ""))
                                        if reaper.ImGui_Selectable(ctx, "Stop measuring") then
                                            delay_measure.cancel("Stopped.")
                                            reaper.ImGui_CloseCurrentPopup(ctx)
                                        end
                                    elseif delayMeasureSaid then
                                        reaper.ImGui_TextDisabled(ctx, tostring(delayMeasureSaid))
                                    end

                                    -- What the last measurement heard, whenever it is wanted
                                    -- after the fact, and where its lanes and delays are changed.
                                    if not busy and delayMeasureRecords and #delayMeasureRecords > 0 then
                                        if reaper.ImGui_Selectable(ctx, "Show recordings and adjust capture") then
                                            delayMeasureWindowOpen = true
                                            reaper.ImGui_CloseCurrentPopup(ctx)
                                        end
                                        setToolTipFunc("What the last measurement played and heard, drawn: the\n" ..
                                            "sound, the pitch of each note, where each note reached the\n" ..
                                            "instrument, and where the answer was read. Where the delays\n" ..
                                            "and the lanes made of them are changed by hand.")
                                    end

                                    -- How sensitive the reading is, in a submenu of its own: it is
                                    -- how what was recorded is read, so it is under the recordings.
                                    if reaper.ImGui_BeginMenu(ctx, "Sensitivity##delayMeasureSensitivity") then
                                        -- Drawn by the recordings window too, where moving them
                                        -- shows what they do. See delaySensitivityControls. With a
                                        -- background behind each slider, which a menu does not
                                        -- paint by itself.
                                        if pushPopupFieldColors then pushPopupFieldColors() end
                                        delaySensitivityControls("Menu")
                                        if popPopupFieldColors then popPopupFieldColors() end

                                        reaper.ImGui_Separator(ctx)
                                        if reaper.ImGui_Selectable(ctx, "Reset sensitivity##delayMeasureResetSensitivity",
                                            false, reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
                                            resetDelaySensitivity()
                                        end
                                        setToolTipFunc("The four back to their defaults.")

                                        reaper.ImGui_EndMenu(ctx)
                                    end
                                end

                                clearAllItem("Delay", delay_measure ~= nil)

                                -- Escape in the instrument picker closes the picker, not this.
                                if escape and not delayInstrumentPickerUp then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- How the measuring goes, in a submenu named for the instrument and the
                            -- range the notes are spread over, in sections: the instrument and its
                            -- range; how many pitches an attack or a repeat is played at and how
                            -- many transitions a legato phrase has; the velocities of each; the
                            -- timings; how far apart two delays have to be to be given lanes; and
                            -- whether it is rendered and put up afterwards. Then the reset, and how
                            -- much it all comes to for each articulation.
                            function delayMeasureSettingsMenu()
                                if not delay_measure then return end
                                appSettings.delayMeasure = appSettings.delayMeasure or {}
                                local store = appSettings.delayMeasure
                                local set = delay_measure.settings(store)
                                local name = delay_measure.noteName
                                local low, high, chosen = delay_measure.rangeFor(set)
                                if not reaper.ImGui_BeginMenu(ctx, "Settings: " .. chosen .. ", " .. name(low) ..
                                    " - " .. name(high) .. "##delayMeasureSettings") then
                                    return
                                end
                                local changed = false
                                local function whole(value, least, most)
                                    return math.max(least, math.min(most, math.floor(tonumber(value) or least)))
                                end

                                -- The instrument, which is where on the keyboard the notes go, and
                                -- the range, which can be changed whichever is picked.
                                reaper.ImGui_SeparatorText(ctx, "Instrument")
                                if reaper.ImGui_Button(ctx, chosen .. "##delayInstrument") then
                                    reaper.ImGui_OpenPopup(ctx, "delayInstrumentPicker")
                                end
                                setToolTipFunc("The instrument being measured, which says where on the\n" ..
                                    "keyboard to play: the notes are spread over its range, so a\n" ..
                                    "library that speaks later at the bottom than at the top is\n" ..
                                    "heard doing so. Or a range of your own.")
                                delayInstrumentPicker()

                                reaper.ImGui_PushItemWidth(ctx, math.ceil(appSettings.fontSize / 100 * 55))
                                if pushPopupFieldColors then pushPopupFieldColors() end
                                local retLow, lowText = reaper.ImGui_InputText(ctx, "From##delayRangeLow", name(low))
                                local lowNumber = retLow and delay_measure.noteNumber(lowText)
                                if lowNumber then
                                    delay_measure.setRange(store, lowNumber, nil)
                                    changed = true
                                end
                                reaper.ImGui_SameLine(ctx)
                                local retHigh, highText = reaper.ImGui_InputText(ctx, "To##delayRangeHigh", name(high))
                                local highNumber = retHigh and delay_measure.noteNumber(highText)
                                if highNumber then
                                    delay_measure.setRange(store, nil, highNumber)
                                    changed = true
                                end
                                if popPopupFieldColors then popPopupFieldColors() end
                                reaper.ImGui_PopItemWidth(ctx)
                                setToolTipFunc("A note name -- C3 is middle C -- or a note number. Picking\n" ..
                                    "an instrument writes its range in, to be changed here. A string\n" ..
                                    "or wind instrument's starts a fifth below its last note: a\n" ..
                                    "library often stops short of it, and a note with nothing under\n" ..
                                    "it times nothing.")

                                reaper.ImGui_PushItemWidth(ctx, math.ceil(appSettings.fontSize / 100 * 90))
                                if pushPopupFieldColors then pushPopupFieldColors() end

                                reaper.ImGui_SeparatorText(ctx, "Pitches")
                                local retNotes, notes = reaper.ImGui_InputInt(ctx, "Attacks and repeats##delayNotes", set.notes)
                                if retNotes then
                                    store.notes = whole(notes, 1, 16)
                                    changed = true
                                end
                                setToolTipFunc("How many pitches an attack or a repeat is measured at,\n" ..
                                    "spread over the range.")
                                local retLegato, legatoNotes = reaper.ImGui_InputInt(ctx,
                                    "Legato transitions##delayLegatoNotes", set.legatoNotes)
                                if retLegato then
                                    store.legatoNotes = whole(legatoNotes, 1, 16)
                                    changed = true
                                end
                                setToolTipFunc("How many transitions a legato phrase has: each note after\n" ..
                                    "the first is one, moving on from the note before.")

                                reaper.ImGui_SeparatorText(ctx, "Velocities")
                                local retMany, many = reaper.ImGui_InputInt(ctx, "Attacks and repeats##delayVelocities",
                                    set.velocities)
                                if retMany then
                                    store.velocities = whole(many, 1, 16)
                                    store.checkVelocity = nil
                                    changed = true
                                end
                                setToolTipFunc("How many velocities an attack or a repeat is played at, from\n" ..
                                    "the softest to the loudest. A soft attack on a sampled\n" ..
                                    "instrument is often later than a hard one, and measured at\n" ..
                                    "more than one, an articulation can be given a lane for each\n" ..
                                    "band. It multiplies the number of runs.\n\n" ..
                                    "A row that filters on velocity is played at velocities its\n" ..
                                    "filter takes.")
                                local retLegatoMany, legatoMany = reaper.ImGui_InputInt(ctx,
                                    "Legato##delayLegatoVelocities", set.legatoVelocities)
                                if retLegatoMany then
                                    store.legatoVelocities = whole(legatoMany, 1, 16)
                                    changed = true
                                end
                                setToolTipFunc("How many velocities a legato phrase is played at, over the\n" ..
                                    "same softest and loudest.")
                                -- The softest and the loudest where either is played at more than
                                -- one, and the one velocity where either is played at one.
                                if set.velocities > 1 or set.legatoVelocities > 1 then
                                    local retLo, lowest = reaper.ImGui_InputInt(ctx, "Softest", set.velocityLow)
                                    if retLo then
                                        store.velocityLow = whole(lowest, 1, 127)
                                        changed = true
                                    end
                                    local retHi, highest = reaper.ImGui_InputInt(ctx, "Loudest", set.velocityHigh)
                                    if retHi then
                                        store.velocityHigh = whole(highest, 1, 127)
                                        changed = true
                                    end
                                end
                                if set.velocities == 1 or set.legatoVelocities == 1 then
                                    local retOne, only = reaper.ImGui_InputInt(ctx, "Velocity", set.velocity)
                                    if retOne then
                                        store.velocity = whole(only, 1, 127)
                                        changed = true
                                    end
                                    setToolTipFunc("The velocity what is played at one velocity is played at.")
                                end

                                reaper.ImGui_SeparatorText(ctx, "Timing")
                                local retGap, gap = reaper.ImGui_InputInt(ctx, "Time between notes (ms)", set.gap)
                                if retGap then
                                    store.gap = whole(gap, 100, 4000)
                                    changed = true
                                end
                                setToolTipFunc("How far apart the notes of a legato phrase are, and how\n" ..
                                    "long before a repeat: long enough for a slow transition to\n" ..
                                    "be over before the next note comes. A row with a speed\n" ..
                                    "filter is still given the time it needs -- the articulation\n" ..
                                    "script is told it by way of the edit cursor.")
                                local retSettle, settle = reaper.ImGui_InputInt(ctx, "Settle (ms)", set.settle)
                                if retSettle then
                                    store.settle = whole(settle, 0, 4000)
                                    changed = true
                                end
                                setToolTipFunc("How long the instrument is left alone after an articulation\n" ..
                                    "is selected, before the note is played. A sampler loading a\n" ..
                                    "new set of samples needs this.")
                                local retWindow, window = reaper.ImGui_InputInt(ctx, "Listen after the last note (ms)",
                                    set.window)
                                if retWindow then
                                    store.window = whole(window, 100, 8000)
                                    changed = true
                                end

                                reaper.ImGui_SeparatorText(ctx, "Lanes")
                                local retThreshold, threshold = reaper.ImGui_InputInt(ctx,
                                    "Split when delays differ by (ms)##delayLaneThreshold", set.laneThreshold)
                                if retThreshold then
                                    store.laneThreshold = whole(threshold, 1, 500)
                                    changed = true
                                end
                                setToolTipFunc("An articulation with no lanes of its own, filtering on\n" ..
                                    "nothing but velocity, is given a lane for its legato, its\n" ..
                                    "repeats or a band of its velocities where their delay differs\n" ..
                                    "from the rest by more than this. A legato lane only where the\n" ..
                                    "legato was measured, a repeat lane only where the repeats\n" ..
                                    "were. Show recordings and adjust capture changes them.")

                                if popPopupFieldColors then popPopupFieldColors() end
                                reaper.ImGui_PopItemWidth(ctx)

                                reaper.ImGui_SeparatorText(ctx, "Measuring")
                                local retOffline, offlineOn = popupCheckbox("Offline", set.offline)
                                if retOffline then
                                    store.offline = offlineOn
                                    changed = true
                                end
                                setToolTipFunc("Render the notes rather than play them. Each articulation's\n" ..
                                    "notes go on a MIDI item on the track, which is rendered to a\n" ..
                                    "file in the temporary folder and read back, and the item and\n" ..
                                    "the file are taken away again. Usually much quicker than\n" ..
                                    "playing, and nothing is heard.\n\n" ..
                                    "The articulation script hears the notes as far apart as they\n" ..
                                    "really are. A row that is only reached by a note played a\n" ..
                                    "precise time after another is said to need measuring live.")
                                local retDebug, debugOn = popupCheckbox("Debug mode", set.debug)
                                if retDebug then
                                    store.debug = debugOn
                                    changed = true
                                end
                                setToolTipFunc("Put up what was recorded once measuring is done: the\n" ..
                                    "sound, the pitch of each note, where each note reached the\n" ..
                                    "instrument and where the answer was read -- for when a\n" ..
                                    "number looks wrong.")

                                reaper.ImGui_Separator(ctx)
                                if reaper.ImGui_Selectable(ctx, "Reset settings##delayMeasureReset",
                                    false, reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
                                    delay_measure.resetSettings(store)
                                    changed = true
                                end
                                setToolTipFunc("The pitches, the velocities, the timings and the lanes'\n" ..
                                    "threshold back to their defaults. The instrument, its range,\n" ..
                                    "offline, debug mode and the sensitivity stay as they are.")

                                -- How much each articulation is checked at, as it stands.
                                local pitches, velocities, transitions, legatoVelocities = delay_measure.checks(store)
                                local function count(n, one, more) return n .. " " .. (n == 1 and one or more) end
                                reaper.ImGui_TextDisabled(ctx, "Checks " .. count(pitches, "pitch", "pitches") ..
                                    " at " .. count(velocities, "velocity", "velocities") .. "; legato " ..
                                    count(transitions, "transition", "transitions") .. " at " ..
                                    count(legatoVelocities, "velocity", "velocities"))
                                setToolTipFunc("For each articulation: an attack or a repeat is played at\n" ..
                                    "each pitch and velocity, and a legato is a phrase moving\n" ..
                                    "through that many transitions at each of its velocities. A\n" ..
                                    "row's filters can make it fewer.")

                                if changed then saveAppSettings() end
                                reaper.ImGui_EndMenu(ctx)
                            end

                            -- What the AA heading offers: filling the column in, the lengths
                            -- and words that filling and the script both go by, and emptying
                            -- the column.
                            --
                            -- The lengths and the words are the same ones the surfaces show
                            -- under Options, drawn by the same module and read out of the same
                            -- ExtState: one set of lengths with two ways in, not two sets that
                            -- look alike.
                            function autoArticulationColumnMenu()
                                if not reaper.ImGui_BeginPopup(ctx, "autoArticulationColumnMenu") then
                                    auto_articulation_ui.closed()
                                    return
                                end

                                if reaper.ImGui_Selectable(ctx, "Auto fill") then
                                    fillAutoArticulation()
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                setToolTipFunc("Works the numbers out again for every articulation, from its\n" ..
                                    "icon and from its name where it has no icon.\n" ..
                                    "Keeps the numbers already given. Undo puts them back.")

                                reaper.ImGui_Separator(ctx)

                                -- A submenu rather than the whole popup: four rows of typing
                                -- under a heading that only has to be read once is more than
                                -- the heading's menu should open with, and Auto fill and
                                -- Clear all are what it is opened for most of the time.
                                if reaper.ImGui_BeginMenu(ctx, "Settings") then
                                    auto_articulation_ui.rows(ctx, {
                                        grey = colorGrey,
                                        tip = setToolTipFunc,
                                        pushField = pushPopupFieldColors,
                                        popField = popPopupFieldColors,
                                        width = appSettings.fontSize,
                                    })
                                    reaper.ImGui_EndMenu(ctx)
                                end

                                clearAllItem("AutoArt", true)

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- The colour box beside an articulation's name, and the wheel it opens.
                            --
                            -- Drawn exactly as the Layer colour box is: the box takes no room of its
                            -- own, so a Dummy claims the space it is drawn in or the column stops at
                            -- the end of the field and the box hangs over the next one.
                            function articulationColorSwatch(id, row)
                                local stored = tableInfo[row] and tableInfo[row].Color
                                local rgb = articulation_colors.rgb(stored)

                                -- The name beside it is the cell's field: asked before this
                                -- takes the cursor, and given the focus when an arrow asks for
                                -- the cell. See cellFieldIsHere.
                                cellFieldIsHere()

                                local _, fieldHeight = reaper.ImGui_GetItemRectSize(ctx)
                                reaper.ImGui_SameLine(ctx, 0, 0)

                                -- An InvisibleButton rather than a Dummy with a hand-rolled hit test.
                                -- It claims the space the column has to size for, exactly as the Dummy
                                -- did, but it is also a real item: ImGui decides whether it is hovered,
                                -- which means it stops at the edge of the table and cannot be clicked
                                -- through something drawn over it. Testing the mouse position against
                                -- the rectangle instead -- which is what this did, and what the Layer
                                -- box still did -- answers yes wherever the pointer is, so the box
                                -- under "Add script to selected tracks" was reachable through it.
                                reaper.ImGui_InvisibleButton(ctx, "##colorBox" .. id,
                                    articulationColorSpace(), fieldHeight)
                                local bx, by = reaper.ImGui_GetItemRectMin(ctx)
                                local bx2, by2 = reaper.ImGui_GetItemRectMax(ctx)

                                -- Up against the right of the space it claimed, rather than hard
                                -- against the field: the gap belongs between the name and the box,
                                -- not after the box.
                                local size = 16
                                local posX = bx2 - size
                                local posY = by + math.floor((by2 - by - size) / 2)
                                local posX2, posY2 = posX + size, posY + size
                                if rgb then
                                    reaper.ImGui_DrawList_AddRectFilled(draw_list, posX, posY, posX2, posY2,
                                        (rgb << 8) | 0xFF, 4)
                                else
                                    -- An outline for a row with no colour, so the box is somewhere to
                                    -- click rather than a gap beside the name.
                                    reaper.ImGui_DrawList_AddRect(draw_list, posX, posY, posX2, posY2,
                                        colorGrey, 4)
                                end

                                if reaper.ImGui_IsItemHovered(ctx) then
                                    -- A name from an imported bank is worth saying out loud: it is why
                                    -- the colour is what it is, and it is about to stop being a name.
                                    if type(stored) == "string" and articulation_colors.named[stored:lower()] then
                                        setToolTipFunc(stored .. "  (from the imported bank)\n" ..
                                            "Choosing a colour here replaces the name with the colour.")
                                    else
                                        setToolTipFunc("Articulation colour")
                                    end
                                end
                                if reaper.ImGui_IsItemClicked(ctx) then
                                    reaper.ImGui_OpenPopup(ctx, "articulationColor" .. id)
                                end
                                articulationColorPopup(id, row)
                            end

                            -- The colour box beside a group's name, and the wheel it opens.
                            --
                            -- Drawn exactly as the articulation's is. What it sets is not: a group is
                            -- a name rather than a row, so the colour goes on to every row carrying
                            -- that name -- picking it on one row of "Shorts" colours the group.
                            --
                            -- A row with no group has nothing to colour, so the box is not drawn at
                            -- all there rather than drawn as an empty outline.
                            function groupColorSwatch(id, row)
                                local group = tableInfo[row] and tableInfo[row].Group
                                if type(group) ~= "string" or group:match("%S") == nil then return end

                                local stored = tableInfo[row].GroupColor
                                -- The colour the group has: the one chosen for it, or the one its
                                -- name lands on. The box shows what the surfaces will show.
                                local rgb = articulation_colors.forGroup(group, stored)

                                -- The group's name is the cell's field: asked before this
                                -- takes the cursor, and given the focus when an arrow asks for
                                -- the cell. See cellFieldIsHere.
                                cellFieldIsHere()

                                local _, fieldHeight = reaper.ImGui_GetItemRectSize(ctx)
                                reaper.ImGui_SameLine(ctx, 0, 0)

                                reaper.ImGui_InvisibleButton(ctx, "##groupColorBox" .. id,
                                    articulationColorSpace(), fieldHeight)
                                local bx, by = reaper.ImGui_GetItemRectMin(ctx)
                                local bx2, by2 = reaper.ImGui_GetItemRectMax(ctx)

                                local size = 16
                                local posX = bx2 - size
                                local posY = by + math.floor((by2 - by - size) / 2)
                                local posX2, posY2 = posX + size, posY + size
                                if rgb then
                                    reaper.ImGui_DrawList_AddRectFilled(draw_list, posX, posY, posX2, posY2,
                                        (rgb << 8) | 0xFF, 4)
                                    -- A group that has not been given one is outlined as well, so a
                                    -- colour worked out from the name is not mistaken for a choice.
                                    if not articulation_colors.has(stored) then
                                        reaper.ImGui_DrawList_AddRect(draw_list, posX, posY, posX2, posY2,
                                            colorGrey, 4)
                                    end
                                else
                                    reaper.ImGui_DrawList_AddRect(draw_list, posX, posY, posX2, posY2,
                                        colorGrey, 4)
                                end

                                if reaper.ImGui_IsItemHovered(ctx) then
                                    if articulation_colors.has(stored) then
                                        setToolTipFunc(group .. " -- colour set by hand.\n" ..
                                            "Set on every articulation in this group.")
                                    else
                                        setToolTipFunc(group .. " -- the colour its name is given.\n" ..
                                            "Choose one here to set the group's colour by hand.")
                                    end
                                end
                                if reaper.ImGui_IsItemClicked(ctx) then
                                    reaper.ImGui_OpenPopup(ctx, "groupColor" .. id)
                                end
                                groupColorPopup(id, row)
                            end

                            -- Every row in the same group as this one, which is what a colour chosen
                            -- here is written to.
                            function groupRowsFor(row)
                                local group = tableInfo[row] and tableInfo[row].Group
                                local rows = {}
                                if type(group) ~= "string" or group:match("%S") == nil then return rows end
                                for r = 1, #(tableInfo or {}) do
                                    if type(tableInfo[r]) == "table" and tableInfo[r].Group == group then
                                        rows[#rows + 1] = r
                                    end
                                end
                                return rows
                            end

                            function groupColorPopup(id, row)
                                if not reaper.ImGui_BeginPopup(ctx, "groupColor" .. id) then return end

                                local group = tableInfo[row] and tableInfo[row].Group
                                local rows = groupRowsFor(row)
                                local stored = tableInfo[row] and tableInfo[row].GroupColor
                                local current = articulation_colors.forGroup(group, stored) or 0x666666

                                reaper.ImGui_TextColored(ctx, colorGrey, tostring(group))

                                local picked, rgb = reaper.ImGui_ColorPicker3(ctx, "##groupColor" .. id,
                                    current, reaper.ImGui_ColorEditFlags_PickerHueWheel())
                                if picked and rgb then
                                    for _, rowKey in ipairs(rows) do
                                        setNewTableValue(rowKey, "GroupColor", articulation_colors.toHex(rgb))
                                    end
                                end

                                -- Back to the colour the name is given, which is not the same as no
                                -- colour at all: a group always has one.
                                if reaper.ImGui_Button(ctx, "Colour from the name##" .. id) then
                                    for _, rowKey in ipairs(rows) do
                                        setNewTableValue(rowKey, "GroupColor", nil)
                                    end
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            function articulationColorPopup(id, row)
                                if not reaper.ImGui_BeginPopup(ctx, "articulationColor" .. id) then return end

                                local rows = iconRowsFor(row)
                                local stored = tableInfo[row] and tableInfo[row].Color
                                -- 0xRRGGBB, because that is what is stored: the importer writes
                                -- "#RRGGBB" and a colour picked here is written the same way, so a map
                                -- holds one kind of value however its colours got there.
                                local current = articulation_colors.rgb(stored) or 0x666666

                                local picked, rgb = reaper.ImGui_ColorPicker3(ctx, "##articColor" .. id,
                                    current, reaper.ImGui_ColorEditFlags_PickerHueWheel())
                                -- One step back for the whole drag, not one per frame of it:
                                -- the wheel writes a colour on every frame a finger is on it,
                                -- and a step each would make undo mean "a little less red".
                                if reaper.ImGui_IsItemActivated(ctx) then
                                    undo_redo.commit({tableInfo, mapping})
                                end
                                if picked and rgb then
                                    for _, rowKey in ipairs(rows) do
                                        setNewTableValue(rowKey, "Color", articulation_colors.toHex(rgb))
                                    end
                                end

                                if reaper.ImGui_Button(ctx, "No color##" .. id) then
                                    undo_redo.commit({tableInfo, mapping})
                                    for _, rowKey in ipairs(rows) do
                                        setNewTableValue(rowKey, "Color", nil)
                                    end
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- The rows an icon chosen in this cell is written to.
                            --
                            -- Picking from a cell inside the selection sets the lot, which is how the
                            -- colour popup behaves and what you want after selecting a band of shorts.
                            -- Picking from a cell outside it sets that one row, because reaching past
                            -- the selection to click a cell is a statement about that cell.
                            function iconRowsFor(row)
                                if selectedArticulations and selectedArticulations[row] then
                                    return selectedArticulationsCountKeys
                                end
                                return { row }
                            end

                            -- How tall an icon is drawn in the table.
                            --
                            -- Against the text rather than in pixels, so the icons keep their
                            -- proportion to the names when the window's own Size is moved, and the
                            -- slider on top of that is what makes the rows taller.
                            function iconCellHeight()
                                return math.ceil(appSettings.fontSize / 100 * 15
                                    * (appSettings.tableIconSize or 100) / 100)
                            end

                            -- How tall a row of the table is.
                            --
                            -- Nothing while the icons fit a line of text, which is the height a row
                            -- has always had; the icon's height plus a margin once it does not. Asked
                            -- for every row, so it is worked out rather than stored: the slider can
                            -- move between one frame and the next.
                            function tableRowHeight()
                                if not (mapping and mapping.Icon) then return 0 end
                                local icon = iconCellHeight()
                                local text = reaper.ImGui_GetTextLineHeight(ctx)
                                if icon <= text then return 0 end
                                return math.ceil(icon + 4)
                            end

                            -- An icon's tooltip: the icon drawn large, with its name under it.
                            --
                            -- Its own tooltip rather than setToolTipFunc, because that one takes text
                            -- and this has to draw. The icon in a cell is the height of a line, which
                            -- is enough to tell two apart and not enough to read one you do not already
                            -- know, so the tooltip is where it is actually shown.
                            function iconTooltip(name)
                                if not showToolTip then return end
                                if not reaper.ImGui_BeginTooltip(ctx) then return end

                                local height = math.ceil(appSettings.fontSize / 100 * 56)
                                local width = math.ceil(articulation_icons.widthFor(height))
                                local tipList = reaper.ImGui_GetWindowDrawList(ctx)

                                -- The tooltip is as wide as the wider of the two, so both are
                                -- centred in that width: centring only the name left the icon
                                -- off to one side whenever the name was the longer.
                                local nameWidth = reaper.ImGui_CalcTextSize(ctx, name, 0, 0)
                                local across = math.max(width, nameWidth)

                                -- Claimed with a Dummy so the tooltip sizes itself around the
                                -- icon: what is drawn takes up no room of its own, and a tooltip
                                -- holding only the name would be the width of the name.
                                reaper.ImGui_Dummy(ctx, across, height)
                                local x, y = reaper.ImGui_GetItemRectMin(ctx)
                                articulation_icons.draw(tipList, name, x + (across - width) / 2, y,
                                    height, reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_Text()))

                                if nameWidth < across then
                                    reaper.ImGui_SetCursorPosX(ctx,
                                        reaper.ImGui_GetCursorPosX(ctx) + (across - nameWidth) / 2)
                                end
                                reaper.ImGui_TextColored(ctx, colorGrey, name)
                                reaper.ImGui_EndTooltip(ctx)
                            end

                            -- The grid of icons, opened from a cell. Searchable, because 130 of them is
                            -- more than anyone will scan, and the names say what they are.
                            function iconPickerPopup(id, row)
                                if not reaper.ImGui_BeginPopup(ctx, "iconPicker" .. id) then return end
                                -- Read at the top of the next frame, where the table's own
                                -- shortcuts are held off by it.
                                iconPickerDrawing = true

                                iconSearch = iconSearch or ""

                                -- Where the keyboard is, as the script browser does it: in the search
                                -- box, or on the grid, and never in both. The box is asked after it is
                                -- drawn, so what is decided here is decided on last frame's answer;
                                -- iconPickerFocus is a request for the next frame, because ImGui gives
                                -- the keyboard to the item drawn after SetKeyboardFocusHere.
                                local searchHadKeyboard = iconSearchActive
                                iconSearchActive = nil

                                if reaper.ImGui_IsWindowAppearing(ctx) then
                                    iconPickerFocus = "search"
                                    iconPickAt = 1
                                    iconPickOnNone = false
                                    iconPickMoved = false
                                    -- Some of these are files on disk rather than cells of the sheet, and
                                    -- one of the folders they come from is the user's own. Looked for
                                    -- again each time this opens, so a picture dropped in there is in the
                                    -- grid on the next open rather than after a restart. Once per open,
                                    -- not once per frame: it is a folder walk.
                                    articulation_icons.rescan()
                                end

                                local found = articulation_icons.search(iconSearch)
                                local columns = articulation_icons.columns
                                iconPickAt = math.max(1, math.min(iconPickAt or 1, math.max(#found, 1)))

                                -- The arrows walk the grid rather than the caret in the search
                                -- field: this popup is a grid of 130 things and walking it is how
                                -- it is used. Round the ends, so holding right goes on through.
                                local function moveBy(step)
                                    iconPickMoved = true
                                    if #found == 0 then return end
                                    if iconPickOnNone then
                                        -- coming back down out of No icon
                                        iconPickOnNone = false
                                        iconPickAt = step > 0 and 1 or #found
                                        return
                                    end
                                    iconPickAt = ((iconPickAt - 1 + step) % #found) + 1
                                end

                                -- Up and down are the grid's whatever has the keyboard, and pressing
                                -- one takes the keyboard off the search box: that is the one gesture
                                -- that says "done typing, now I am picking". Left and right are the
                                -- caret's while the box has it, or there would be no way of correcting
                                -- a search, and the grid's once it does not.
                                local gridHasKeyboard = not searchHadKeyboard
                                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_DownArrow()) then
                                    moveBy(columns)
                                    iconPickerFocus = "sink"
                                elseif reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_UpArrow()) then
                                    -- Up out of the first row reaches No icon, which is the only
                                    -- thing above the grid.
                                    if not iconPickOnNone and #found > 0 and iconPickAt <= columns then
                                        iconPickOnNone = true
                                        iconPickMoved = true
                                    else
                                        moveBy(-columns)
                                    end
                                    iconPickerFocus = "sink"
                                elseif gridHasKeyboard then
                                    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_RightArrow()) then
                                        moveBy(1)
                                    elseif reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_LeftArrow()) then
                                        moveBy(-1)
                                    end
                                end

                                -- Typing goes back to the search, wherever the keyboard was. The
                                -- character is put in by hand: the frame it arrives in is the frame
                                -- before the box has the keyboard, so the box would never see it.
                                -- It is appended rather than replacing what is there -- walking the
                                -- grid and then adding a letter is narrowing the same search, not
                                -- starting a new one.
                                local function backToSearch()
                                    iconPickerFocus = "search"
                                    iconPickAt = 1
                                    iconPickOnNone = false
                                    iconPickMoved = false
                                    -- Taking the keyboard selects everything in the box, so the next
                                    -- letter would replace what was just typed. Two frames of clearing
                                    -- the selection: the one it takes the keyboard in, and the one
                                    -- after, by which time it has settled.
                                    iconClearSelection = 2
                                end

                                if gridHasKeyboard then
                                    local held = reaper.ImGui_GetKeyMods(ctx) ~= 0
                                    -- Bounded, because this runs every frame: a queue that never said
                                    -- it had ended would stop REAPER responding rather than give a
                                    -- wrong answer, and nobody types sixteen characters in one frame.
                                    for index = 0, 15 do
                                        local got, char = reaper.ImGui_GetInputQueueCharacter(ctx, index)
                                        if not got then break end
                                        -- Printable, and not the space bar: a search never starts with
                                        -- one, and the modifiers are left alone -- cmd+S is not an S.
                                        if not held and char > 32 and char < 127 then
                                            iconSearch = iconSearch .. string.char(char)
                                            backToSearch()
                                        end
                                    end
                                    -- And backspace takes the last character off, which is the other
                                    -- half of the same thing: it would be odd for a letter to reach
                                    -- the box and the key that undoes it not to.
                                    if not held and reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Backspace())
                                       and iconSearch ~= "" then
                                        iconSearch = dropLastCharacter(iconSearch)
                                        backToSearch()
                                    end
                                end

                                reaper.ImGui_SetNextItemWidth(ctx, math.ceil(appSettings.fontSize / 100 * 220))
                                if iconPickerFocus == "search" then
                                    reaper.ImGui_SetKeyboardFocusHere(ctx)
                                    iconPickerFocus = nil
                                end

                                -- The caret goes to the end of what is there rather than over it, for
                                -- the frames just after the box takes the keyboard by somebody typing.
                                local searchCallback = nil
                                if iconClearSelection and iconClearSelection > 0 then
                                    iconClearSelection = iconClearSelection - 1
                                    if not reaper.ImGui_ValidatePtr(iconKeepTyped, "ImGui_Function*") then
                                        iconKeepTyped = reaper.ImGui_CreateFunctionFromEEL(
                                            "InputTextCallback_ClearSelection();")
                                        reaper.ImGui_Attach(ctx, iconKeepTyped)
                                    end
                                    searchCallback = iconKeepTyped
                                end
                                -- A popup paints no frame behind a field, so without this the box
                                -- reads as the word "Search" sitting loose at the top of the picker
                                -- rather than as somewhere to type. Same colours as the fields in the
                                -- heading menus, so every field in a popup looks like one thing.
                                if pushPopupFieldColors then pushPopupFieldColors() end
                                local typed, text = reaper.ImGui_InputTextWithHint(ctx, "##iconSearch" .. id,
                                    "Search", iconSearch,
                                    searchCallback and reaper.ImGui_InputTextFlags_CallbackAlways() or nil,
                                    searchCallback)
                                if popPopupFieldColors then popPopupFieldColors() end
                                if reaper.ImGui_IsItemActive(ctx) then iconSearchActive = true end

                                -- A search narrows the grid, so whatever was picked out before is
                                -- no longer where it was. The first of what is left is picked out
                                -- instead, and stays the pick until an arrow is used: typing a few
                                -- letters and pressing enter is the quick way through this.
                                if typed then
                                    iconSearch = text
                                    iconPickAt = 1
                                    iconPickOnNone = false
                                    iconPickMoved = false
                                    found = articulation_icons.search(iconSearch)
                                    iconPickAt = math.max(1, math.min(iconPickAt, math.max(#found, 1)))
                                end

                                -- Somewhere for the keyboard to go when the grid wants it. There is no
                                -- call that says "focus nothing": a text box keeps the keyboard until
                                -- something else takes it, so the something else is this, a button of
                                -- no size drawn where nothing visible is pushed about by it.
                                reaper.ImGui_SameLine(ctx)
                                if iconPickerFocus == "sink" then
                                    reaper.ImGui_SetKeyboardFocusHere(ctx)
                                    iconPickerFocus = nil
                                end
                                reaper.ImGui_InvisibleButton(ctx, "##iconFocusSink" .. id, 1, 1)

                                -- Bigger and smaller from the keyboard, so the grid can be
                                -- sized without reaching for the slider while walking it.
                                local function sizeBy(step)
                                    local size = (appSettings.pickerIconSize or 150) + step
                                    appSettings.pickerIconSize = math.max(50, math.min(400, size))
                                    saveAppSettings()
                                end
                                if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Equal())
                                   or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadAdd()) then
                                    sizeBy(25)
                                elseif reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Minus())
                                       or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadSubtract()) then
                                    sizeBy(-25)
                                end

                                local pickedName = (not iconPickOnNone) and found[iconPickAt] or nil
                                local accept = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter())
                                             or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadEnter())

                                -- One step back, before the icon changes. Picking one is an
                                -- edit like any other -- and it is one of the easier ones to
                                -- make by accident, since a band of rows selected takes the
                                -- lot. Taken before the write, so what goes on the stack is
                                -- the table as it was.
                                local function chooseNone()
                                    undo_redo.commit({tableInfo, mapping})
                                    for _, rowKey in ipairs(iconRowsFor(row)) do
                                        setNewTableValue(rowKey, "Icon", nil)
                                    end
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                local function choose(name)
                                    undo_redo.commit({tableInfo, mapping})
                                    for _, rowKey in ipairs(iconRowsFor(row)) do
                                        setNewTableValue(rowKey, "Icon", name)
                                    end
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end

                                reaper.ImGui_SameLine(ctx)
                                if iconPickOnNone then
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(),
                                        reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_ButtonActive()))
                                end
                                local noneClicked = reaper.ImGui_Button(ctx, "No icon##" .. id)
                                if iconPickOnNone then reaper.ImGui_PopStyleColor(ctx) end
                                setToolTipFunc("Leave this articulation without an icon, so the\n" ..
                                    "table and the surfaces show its name instead." ..
                                    (key_commands.firstText("icon.none")
                                        and ("\n\n" .. key_commands.firstText("icon.none")) or ""))

                                -- The guess the heading's Auto fill makes, for one row.
                                --
                                -- Here as well as there because this is where somebody is
                                -- standing when they are looking for an icon: the name is in
                                -- front of them, and the answer the name already asks for is
                                -- a keystroke away rather than a column to fill and undo.
                                -- The same guess, so the two cannot disagree.
                                local function findByName()
                                    local info = tableInfo[row]
                                    local guessed = articulation_icons.guess(
                                        info and info.Title, info and info.Group)
                                    if guessed then choose(guessed) end
                                end
                                reaper.ImGui_SameLine(ctx)
                                local findNow = key_commands.pressed("icon.find")
                                if reaper.ImGui_Button(ctx, "Find##" .. id) or findNow then
                                    findByName()
                                end
                                setToolTipFunc("Pick the icon this articulation's name asks for,\n" ..
                                    "and its group where the name says nothing." ..
                                    "\n\nThe same guess the Icon heading's Auto fill makes." ..
                                    (key_commands.firstText("icon.find")
                                        and ("\n\n" .. key_commands.firstText("icon.find")) or ""))

                                -- How big they are drawn, beside the thing that clears them, because
                                -- both are about the grid rather than about any one icon.
                                reaper.ImGui_SameLine(ctx)
                                reaper.ImGui_SetNextItemWidth(ctx, math.ceil(appSettings.fontSize / 100 * 110))
                                if pushPopupFieldColors then pushPopupFieldColors() end
                                local sized, iconSize = reaper.ImGui_SliderInt(ctx, "Size##iconPicker" .. id,
                                    appSettings.pickerIconSize or 150, 50, 400)
                                if popPopupFieldColors then popPopupFieldColors() end
                                if sized then
                                    appSettings.pickerIconSize = iconSize
                                    saveAppSettings()
                                end
                                setToolTipFunc("How big the icons are drawn here, which is only\n" ..
                                    "about looking at them: it is not the size they are\n" ..
                                    "drawn at in the table or on the surfaces." ..
                                    "\n\n+ and - while the picker is open")

                                -- The way in for icons of the user's own. A folder nobody can find is
                                -- a folder nobody uses, and the picker is where somebody is standing
                                -- when they notice the icon they want is not here. The folder is made
                                -- if it is not there yet, and the note on how to draw one is written
                                -- into it, so what opens is never an empty window.
                                reaper.ImGui_SameLine(ctx)
                                if reaper.ImGui_Button(ctx, "User icon folder##" .. id) then
                                    local userFolder = articulation_icons.prepareUserFolder()
                                    if userFolder then
                                        file_handling.openFolderInExplorer(userFolder)
                                        -- Walked again straight away rather than within the second
                                        -- the picker usually waits: somebody who went to the folder
                                        -- went there to put something in it.
                                        articulation_icons.rescan()
                                    end
                                end
                                setToolTipFunc("Open the folder for your own icons in "
                                    .. file_handling.fileManagerName() .. "."
                                    .. "\n\nA PNG dropped in there, or in any folder inside it,"
                                    .. "\nis offered here by its file name."
                                    .. "\nHow to draw one is in the note in the folder.")

                                if #found == 0 then
                                    reaper.ImGui_TextColored(ctx, colorGrey, "Nothing matches that")
                                end

                                -- 100 is a line of text, as in the table; these start half again
                                -- bigger because they are being compared, not glanced at.
                                local height = math.ceil(appSettings.fontSize / 100 * 26
                                    * (appSettings.pickerIconSize or 150) / 100)
                                local width = math.ceil(articulation_icons.widthFor(height))
                                local tint = reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_Text())
                                local popupList = reaper.ImGui_GetWindowDrawList(ctx)
                                local current = tableInfo[row] and tableInfo[row].Icon

                                for i, name in ipairs(found) do
                                    -- The sheet's own 13, so a search that matches everything lays the
                                    -- grid out the way the sheet reads.
                                    if i % columns ~= 1 and i > 1 then
                                        reaper.ImGui_SameLine(ctx)
                                    end
                                    -- What the arrows are on, or -- before they have been used --
                                    -- the icon this articulation already has.
                                    local marked = (name == pickedName)
                                        or (not iconPickMoved and not pickedName and name == current)
                                    if marked then
                                        reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(),
                                            reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_ButtonActive()))
                                    end
                                    local pressed = reaper.ImGui_Button(ctx, "##icon" .. id .. name,
                                        width + 8, height + 4)
                                    if marked then reaper.ImGui_PopStyleColor(ctx) end

                                    local x, y = reaper.ImGui_GetItemRectMin(ctx)
                                    articulation_icons.draw(popupList, name, x + 4, y + 2, height, tint)
                                    if reaper.ImGui_IsItemHovered(ctx) then iconTooltip(name) end

                                    if pressed then choose(name) end
                                end

                                -- A key takes the icon off without having to walk up to the
                                -- button that does it (cmd+n unless changed).
                                local clearNow = key_commands.pressed("icon.none")

                                if noneClicked or clearNow or (accept and iconPickOnNone) then
                                    chooseNone()
                                elseif accept and pickedName then
                                    choose(pickedName)
                                end

                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            -- The Icon cell: the icon as it stands, and a click to change it.
                            --
                            -- A button rather than a field, because the value is one of a fixed set and
                            -- nobody is going to type "acciaccatura-quarter" by hand.
                            function modifyIcon(id, columnName, row, column, size)
                                local name = tableInfo[row] and tableInfo[row][columnName]
                                local height = iconCellHeight()

                                if reaper.ImGui_Button(ctx, "##iconCell" .. id, size, 0) then
                                    reaper.ImGui_OpenPopup(ctx, "iconPicker" .. id)
                                    iconSearch = ""
                                end

                                local x, y = reaper.ImGui_GetItemRectMin(ctx)
                                local x2, y2 = reaper.ImGui_GetItemRectMax(ctx)
                                local drawn = false
                                if articulation_icons.has(name) then
                                    -- Centred in the cell, which is the only way it reads as a value
                                    -- rather than as decoration on a button.
                                    local iconWidth = articulation_icons.widthFor(height)
                                    drawn = articulation_icons.draw(draw_list, name,
                                        x + (x2 - x - iconWidth) / 2, y + (y2 - y - height) / 2,
                                        height, reaper.ImGui_GetStyleColor(ctx, reaper.ImGui_Col_Text()))
                                end
                                if drawn then
                                    if reaper.ImGui_IsItemHovered(ctx) then iconTooltip(name) end
                                elseif name ~= nil and name ~= "" then
                                    -- A name the sheet does not have: say so rather than show an empty
                                    -- cell that looks like no icon was ever chosen.
                                    setToolTipFunc(tostring(name) .. "\nNot an icon this sheet has")
                                end
                                iconPickerPopup(id, row)
                            end


                            ------------------------------------------------------------------------------------------
                            ------------------------------------------------------------------------------------------
                            ------------------------------------------------------------------------------------------
                            
                            -- Both sides of the text, twice over: the field pads it, and so
                            -- does the cell the field sits in.
                            local framePadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_FramePadding())
                            local cellPadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                            tableWidth, tableSizes = mapping_handling.getTableSizes(appSettings.fontSize,
                                appSettings.tableSizeTitle, appSettings.tableSizeGroup,
                                longestColumnValues(),
                                math.ceil((framePadX or 0) * 2) + math.ceil((cellPadX or 4) * 2),
                                mapping and mapping.Color,
                                columnNames,
                                mapping and mapping.GroupColor)
                            
                    
                            tableWidth = tableWidth + ((#mappingType - 1) * 13) + (tableSizes.Play + 9) +20--+ 10 --+ 26-- + 24 + 24
    
                            --reaper.ImGui_SetCursorPosY(ctx, tableY)
                            --reaper.ImGui_SetCursorPosX(ctx, tableX + 30)
                            
                            --if not windowW then windowW = 200; windowH = 1 end
                            local childSizeW = windowW - 20 < tableWidth and windowW - 20 or tableWidth
                            tableHeight = windowH - tableY - (bottomRowSpace() + 10)
                            if reaper.ImGui_BeginChild(ctx, "tablechild2", childSizeW, tableHeight) then

                                tableFlags =
                                                reaper.ImGui_TableFlags_ScrollY()
                                                | reaper.ImGui_TableFlags_ScrollX()
                                                | reaper.ImGui_TableFlags_RowBg()
                                                | reaper.ImGui_TableFlags_NoHostExtendX()
                                                | reaper.ImGui_TableFlags_NoHostExtendY()

                                                | reaper.ImGui_TableFlags_Borders()

                                -- Auditioning an articulation: what it sends, the note-off
                                -- that follows it, and the script bypass around the pair.
                                --
                                -- Out here rather than inside the table below, which is where
                                -- it was. The table is only one of the things this panel can
                                -- show: with a surface preview up, the table is not drawn, so
                                -- none of this was defined and a press on the preview had
                                -- nothing to send with -- and, worse, a note already sounding
                                -- would have had nothing to turn it off, because the timer
                                -- that does that is in here too.
                                function bypassAnyArticulationScriptOnSelectedTracks(bypass)
                                    anyArticulationScriptOnSelectedTrackHasBeenBypassed = false
                                    for i = 0, reaper.CountSelectedTracks(0) - 1 do
                                        local track = reaper.GetSelectedTrack(0, i)
                                        
                                        local fxIndex
                                        local fxAmount = reaper.TrackFX_GetCount(track)
                                        for i = 0, fxAmount - 1 do
                                            _, fxName = reaper.TrackFX_GetFXName(track, i)
                                            if fxName:match("Articulation Script") ~= nil then
                                                fxIndex = i
                                                break
                                            end
                                        end
                                        if fxIndex then
                                            anyArticulationScriptOnSelectedTrackHasBeenBypassed = bypass
                                            reaper.TrackFX_SetEnabled(track, fxIndex, not bypass)
                                        end
                                    end 
                                end
                                
                                function findNoteToPlay(row) 
                                    local sendNote = appSettings.auditionNote 
                                    local msg2 = sendNote
                                    if (tableInfo[row] and tableInfo[row]["Pitch"] and tableInfo[row]["Pitch"] ~= "") then
                                        if not tableInfo[row]["PitchType"] or tableInfo[row]["PitchType"] == "" or tableInfo[row]["PitchType"] == "Fixed" then 
                                        elseif tableInfo[row]["PitchType"] == "Minimum" then
                                            if msg2 < tableInfo[row]["Pitch"] then 
                                                msg2 = tableInfo[row]["Pitch"]
                                            end
                                        elseif tableInfo[row]["PitchType"] == "Maximum" then
                                            if msg2 > tableInfo[row]["Pitch"] then 
                                                msg2 = tableInfo[row]["Pitch"]
                                            end
                                        elseif tableInfo[row]["PitchType"] == "Within" then
                                            if msg2 < tableInfo[row]["Pitch"] or msg2 > tableInfo[row]["Pitch2"] then 
                                                if msg2 < tableInfo[row]["Pitch"] then
                                                    msg2 = tableInfo[row]["Pitch"]
                                                elseif msg2 > tableInfo[row]["Pitch2"] then
                                                    msg2 = tableInfo[row]["Pitch2"]
                                                end
                                            end
                                        elseif tableInfo[row]["PitchType"] == "Outside" then
                                            if msg2 > tableInfo[row]["Pitch"] or msg2 < tableInfo[row]["Pitch2"] then 
                                                if msg2 > tableInfo[row]["Pitch"] then
                                                    msg2 = tableInfo[row]["Pitch"]
                                                elseif msg2 < tableInfo[row]["Pitch2"] then
                                                    msg2 = tableInfo[row]["Pitch2"]
                                                end
                                            end
                                        end
                                    end
                                    return msg2
                                end
                                
                                function sendANoteArticulation(row, channelOffset, triggerType) 
                                    playingArticulationId = row
                                    playingArticulationTime = reaper.time_precise() 
                                    mouseOrKeyHasTriggeredArticulation = triggerType
                                    reaper.StuffMIDIMessage(0, 0x90 + channelOffset, findNoteToPlay(row) , appSettings.auditionVelocity)
                                end
                                
                                function findChannelOffset(row) 
                                    -- An emptied cell is "", which is no channel: channel 1.
                                    local channel = tonumber(tableInfo[row]["Channel"])
                                    return channel and (channel - 1) or 0
                                end
                                
                                if playingArticulationTime and reaper.ImGui_IsMouseReleased(ctx, 0) and mouseOrKeyHasTriggeredArticulation == "mouse" then 
                                    mouseOrKeyHasTriggeredArticulation = nil
                                end
                                
                                -- Its key coming up ends it, whatever is still held: the
                                -- modifiers are often let go first.
                                if playingArticulationTime and key_commands.keyReleased("art.play") and mouseOrKeyHasTriggeredArticulation == "key" then
                                    mouseOrKeyHasTriggeredArticulation = nil
                                end
                                
                                if playingArticulationTime and reaper.time_precise() - playingArticulationTime > 1 then
                                    if not mouseOrKeyHasTriggeredArticulation then
                                        if playingArticulationTime then 
                                            reaper.StuffMIDIMessage(0, 0x80 + findChannelOffset(playingArticulationId), findNoteToPlay(playingArticulationId) , 64) 
                                            playingArticulationId = nil
                                            playingArticulationTime = nil 
                                            unbypassAnyArticulationMapTime = reaper.time_precise()
                                        end 
                                    end
                                end
                                
                                if anyArticulationScriptOnSelectedTrackHasBeenBypassed and unbypassAnyArticulationMapTime then
                                    if reaper.time_precise() - unbypassAnyArticulationMapTime > 0.1 then
                                        bypassAnyArticulationScriptOnSelectedTracks(false)
                                        unbypassAnyArticulationMapTime = nil
                                    end
                                end

                                -- Every articulation being played in turn, moved along a frame:
                                -- after the timer above, which is what lets each one go.
                                stepPlayAll()
                                
                                function sendArticulation(row, triggerType)
                                    
                                    bypassAnyArticulationScriptOnSelectedTracks(true)
                                    if playingArticulationId then
                                        reaper.StuffMIDIMessage(0, 0x80 + findChannelOffset(playingArticulationId) , findNoteToPlay(playingArticulationId) , 64)
                                    end
                                    
                                    local channelOffset = findChannelOffset(row) 
                                    for column = 1, columnAmount do 
                                        columnName = mappingType[column]
                                        if mapping_handling.getNoteNumber(columnName) then  
                                            -- Asked of the value rather than of the cell: a cell emptied before
                                            -- this was fixed holds "", which is true in Lua and is not a byte.
                                            local msg2 = tonumber(tableInfo[row][columnName])
                                            local heldNote = tableInfo[row][columnName .. "Held"]
                                            if msg2 then 
                                                local msg3 = tonumber(tableInfo[row] and tableInfo[row][columnName.. "Velocity"]) or 127
                                                reaper.StuffMIDIMessage(0, 0x90 + channelOffset, msg2, msg3)
                                                if not heldNote then 
                                                    reaper.StuffMIDIMessage(0, 0x80 + channelOffset, msg2, msg3)
                                                end
                                            end
                                        elseif mapping_handling.getCCNumber(columnName) then 
                                            local msg2 = mapping_handling.getCCNumber(columnName)
                                            -- Playing an articulation is hearing it switched ON, so a value
                                            -- written to follow the toggle is heard at full. Without this a
                                            -- T was not a number and the CC was quietly left out.
                                            local raw = tableInfo[row][columnName]
                                            local msg3 = mapping_handling.isToggleValue(raw)
                                                and mapping_handling.toggleValue(raw, "cc", true)
                                                or tonumber(raw)
                                            if msg2 and msg3 then 
                                                reaper.StuffMIDIMessage(0, 0xB0 + channelOffset, msg2, msg3)
                                            end
                                        end
                                    end
                                    
                                    sendANoteArticulation(row, channelOffset, triggerType)
                                    
                                    for column = 1, columnAmount do 
                                        columnName = mappingType[column]
                                        if mapping_handling.getNoteNumber(columnName) then  
                                            local msg2 = tonumber(tableInfo[row][columnName])
                                            if msg2 then 
                                                reaper.StuffMIDIMessage(0, 0x80 + channelOffset, msg2, 64) 
                                            end
                                        end
                                    end
                                    
                                end

                                if reaper.ImGui_BeginTable(ctx, 'table1', columnAmount + 1, tableFlags) then --, tableWidth - 10, windowH - tableY - 40) then -- ,reaper.ImGui_GetTextLineHeightWithSpacing(ctx) * 20) then
                                    -- Group and Title both stay put when there is a Group
                                    -- column; it used to freeze a fixed two, so Group took
                                    -- the slot and the name scrolled away.
                                    reaper.ImGui_TableSetupScrollFreeze(ctx, features.frozenColumnCount(mappingType), 1)
                                    -- Display headers so we can inspect their interaction with borders.
                                    -- (Headers are not the main purpose of this section of the demo, so we are not elaborating on them too much. See other sections for details)
                                    reaper.ImGui_TableSetupColumn(ctx, "play", reaper.ImGui_TableColumnFlags_WidthFixed(), tableSizes.Play)
                                    
                                    for _, mappingName in ipairs(mappingType) do 
                                        local tbSize = tableSizes[mappingName]
                                        if not tbSize then                                             
                                            if mapping_handling.getNoteNumber(mappingName) then                                                
                                                tbSize = tableSizes.Note                                                                                
                                            elseif mapping_handling.getCCNumber(mappingName) then                                                
                                                tbSize = tableSizes.CC   
                                            --else
                                            --    tbSize = tableSizes.Others 
                                            end
                                        end
                                        
                                        --reaper.ImGui_TableSetupColumn(ctx, mappingName, reaper.ImGui_TableColumnFlags_WidthFixed(), tbSize)
                                    end
                                    
        
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), 0)
        
                                    -- reaper.ImGui_TableHeadersRow(ctx)
                                    -- Instead of calling TableHeadersRow() we'll submit custom headers ourselves
                                    reaper.ImGui_TableNextRow(ctx)--, reaper.ImGui_TableRowFlags_Headers())

                                    -- The play column's heading: the note and velocity an
                                    -- articulation is played with, and every one played in
                                    -- turn. A play sign, as the rows below have their rings.
                                    -- See playColumnMenu.
                                    reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                    reaper.ImGui_InvisibleButton(ctx, "##playColumnHeading", tableSizes.Play,
                                        reaper.ImGui_GetFrameHeight(ctx))
                                    local playHeadingHovered = reaper.ImGui_IsItemHovered(ctx)
                                    if reaper.ImGui_IsItemClicked(ctx) then
                                        reaper.ImGui_OpenPopup(ctx, "playColumnMenu")
                                    end
                                    setToolTipFunc("Click to set the note and velocity the articulations are\n" ..
                                        "played with, or to play them all in turn")
                                    do
                                        local headingX, headingY = reaper.ImGui_GetItemRectMin(ctx)
                                        local headingW, headingH = reaper.ImGui_GetItemRectSize(ctx)
                                        local middleX, middleY = headingX + headingW / 2, headingY + headingH / 2
                                        local half = math.max(3, math.ceil(tableSizes.Play / 20 * 5))
                                        reaper.ImGui_DrawList_AddTriangleFilled(reaper.ImGui_GetWindowDrawList(ctx),
                                            middleX - half * 0.6, middleY - half, middleX - half * 0.6, middleY + half,
                                            middleX + half, middleY,
                                            (playHeadingHovered or playAllState) and colorLightGrey or colorGrey)
                                    end
                                    playColumnMenu()

                                    for column = 1, columnAmount  do
                                        reaper.ImGui_TableSetColumnIndex(ctx, column)
                                        -- Where this cell's content starts on screen, so the
                                        -- line between this column and the next can be found.
                                        local cellStartX, cellStartY = reaper.ImGui_GetCursorScreenPos(ctx)
                                        local column_name = mappingType[column] -- reaper.ImGui_TableGetColumnName(ctx, column) -- Retrieve name passed to TableSetupColumn()

                                        -- Drag the line at the right-hand end of a Group
                                        -- or Title heading to set its width.
                                        --
                                        -- Positioned from this column's own cell, which is
                                        -- frozen, so it holds still however far the table
                                        -- is scrolled. Taking it from the cell after this
                                        -- one did not: that cell scrolls, and the zone
                                        -- slid out from under the line with it.
                                        --
                                        -- Placed by screen position rather than by SameLine
                                        -- so it sits across the line instead of stopping
                                        -- short of it, and the cursor is put back before
                                        -- the heading is drawn.
                                        local widthSetting = features.widthSetting(column_name)
                                        local resizeWidth = tableSizes[column_name]
                                        if widthSetting and resizeWidth then
                                            local reach = 4
                                            local cellPadX = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                                            local lineX = cellStartX + resizeWidth + (cellPadX or 0)

                                            reaper.ImGui_SetCursorScreenPos(ctx, lineX - reach, cellStartY)
                                            reaper.ImGui_InvisibleButton(ctx, "##width" .. column_name,
                                                reach * 2, reaper.ImGui_GetFrameHeight(ctx))

                                            if reaper.ImGui_IsItemHovered(ctx) or reaper.ImGui_IsItemActive(ctx) then
                                                reaper.ImGui_SetMouseCursor(ctx, reaper.ImGui_MouseCursor_ResizeEW())
                                            end
                                            if reaper.ImGui_IsItemActive(ctx) then
                                                resizingColumn = column_name
                                                local dragX = reaper.ImGui_GetMouseDragDelta(ctx, nil, nil, reaper.ImGui_MouseButton_Left(), 0)
                                                if dragX and math.abs(dragX) >= 1 then
                                                    -- The setting is unscaled; the column is
                                                    -- drawn at fontSize per cent of it, so the
                                                    -- pixels dragged are converted back.
                                                    local perCent = (appSettings.fontSize and appSettings.fontSize > 0) and appSettings.fontSize or 100
                                                    local stored = appSettings[widthSetting] or 100
                                                    appSettings[widthSetting] = math.max(40, math.min(600, stored + dragX * 100 / perCent))
                                                    reaper.ImGui_ResetMouseDragDelta(ctx, reaper.ImGui_MouseButton_Left())
                                                end
                                            end

                                            -- Back to where the heading goes. The heading is
                                            -- drawn straight after, so the cursor is not left
                                            -- moved with nothing submitted behind it.
                                            reaper.ImGui_SetCursorScreenPos(ctx, cellStartX, cellStartY)
                                        end

                                        visualColumnName = mapping_handling.getVisualColumnName(column_name)
                                        
                                        reaper.ImGui_AlignTextToFramePadding(ctx)
                                        
                                        reaper.ImGui_Text(ctx, visualColumnName)
                                        --reaper.ImGui_TextWrapped(ctx, visualColumnName)
                                        if features.renameable(column_name) then
                                            -- A Note or CC heading is a slot number and
                                            -- says nothing about what the column is for,
                                            -- so it is the one worth naming.
                                            if reaper.ImGui_IsItemClicked(ctx) then
                                                -- The name given, if there is one. A column with
                                                -- none opens on an empty field, so the hint behind
                                                -- it can say what the column is called instead.
                                                columnRenameText =
                                                    (columnNames and columnNames[column_name]) or ""
                                                columnRenameOpening = true
                                                reaper.ImGui_OpenPopup(ctx, "renameColumn" .. column_name)
                                            end
                                            setToolTipFunc((tipTable[column_name] and tipTable[column_name] .. "\n" or "")
                                                .. "Click to name this column")
                                            columnRenamePopup(column_name)
                                        elseif column_name == "SD" then
                                            if reaper.ImGui_IsItemClicked(ctx) then
                                                reaper.ImGui_OpenPopup(ctx, "streamdeckColumnMenu")
                                            end
                                            setToolTipFunc((tipTable[column_name] and tipTable[column_name] .. "\n" or "")
                                                .. "Click to sort the numbers out")
                                            streamdeckColumnMenu()
                                        elseif column_name == "KT" then
                                            if reaper.ImGui_IsItemClicked(ctx) then
                                                reaper.ImGui_OpenPopup(ctx, "keyboardTriggerColumnMenu")
                                            end
                                            setToolTipFunc((tipTable[column_name] and tipTable[column_name] .. "\n" or "")
                                                .. "Click to sort the keys out")
                                            keyboardTriggerColumnMenu()
                                        elseif column_name == "AutoArt" then
                                            -- The heading is the only place that holds the
                                            -- whole column at once, and the only place with
                                            -- room for the lengths the numbers stand for.
                                            if reaper.ImGui_IsItemClicked(ctx) then
                                                reaper.ImGui_OpenPopup(ctx, "autoArticulationColumnMenu")
                                            end
                                            setToolTipFunc((tipTable[column_name] and tipTable[column_name] .. "\n" or "")
                                                .. "Click for the note lengths and the words they are found by")
                                            autoArticulationColumnMenu()
                                        elseif column_name == "Icon" then
                                            -- The heading is the only place that can act on
                                            -- the whole column at once, so it is where
                                            -- filling it in and emptying it live.
                                            if reaper.ImGui_IsItemClicked(ctx) then
                                                reaper.ImGui_OpenPopup(ctx, "iconColumnMenu")
                                            end
                                            setToolTipFunc("Click to fill the column in or empty it")
                                            iconColumnMenu()
                                        elseif column_name == "Delay" then
                                            -- The heading is where the whole column can be
                                            -- filled in at once, and filling this one in means
                                            -- playing every articulation and timing it.
                                            if reaper.ImGui_IsItemClicked(ctx) then
                                                reaper.ImGui_OpenPopup(ctx, "delayColumnMenu")
                                            end
                                            setToolTipFunc((tipTable[column_name] and tipTable[column_name] .. "\n" or "")
                                                .. (delay_measure
                                                    and "Click to measure the delays, or to empty this column"
                                                    or "Click to empty this column"))
                                            delayColumnMenu()
                                        else
                                            if reaper.ImGui_IsItemClicked(ctx) then
                                                reaper.ImGui_OpenPopup(ctx, "columnHeadingMenu" .. column_name)
                                            end
                                            setToolTipFunc((tipTable[column_name] and tipTable[column_name] .. "\n" or "")
                                                .. (column_name == "Group"
                                                    and "Click for how groups are used, and to empty this column"
                                                    or "Click to empty this column"))
                                            columnHeadingMenu(column_name)
                                        end
                                        
                                        -- Held, on every Note column, whether or not the
                                        -- column shows a box on each articulation.
                                        --
                                        -- The two are different things: the heading holds
                                        -- the whole column at once, which is what most maps
                                        -- want, and the boxes are for holding some notes and
                                        -- not others. Hiding the heading with the boxes meant
                                        -- the common case could only be reached by turning on
                                        -- the uncommon one.
                                        if mapping_handling.getNoteNumber(column_name) then 
                                            local clean = mapping_handling.getNoteNumber(column_name)
                                            reaper.ImGui_SameLine(ctx)--, 38)
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent) 
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), colorGrey)
                                            -- All or nothing, rather than "any": with a
                                            -- column half held, asking for held got the
                                            -- half that were not, which read as the button
                                            -- doing the opposite of what it said.
                                            local rows = articulationRows()
                                            local allHeld, anyHeld = heldAcross(column_name, rows)

                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(),
                                                allHeld and colorWhite
                                                or (anyHeld and colorGrey or colorLightGrey))
                                            if reaper.ImGui_Button(ctx, "Held##" .. clean) then  
                                                setHeldOn(column_name, rows, not allHeld)
                                            end
                                            setToolTipFunc(allHeld
                                                and "Every articulation holds this note. Click to release them all."
                                                or "Click to hold this note on every articulation.")
                                            reaper.ImGui_PopStyleColor(ctx, 3)
                                            
                                            visualColumnName = visualColumnName .. " Held "
                                        end
                                        
                                        -- Title is part of every map, so it has no remove
                                        -- button; the registry is what says so now.
                                        if features.removable(column_name) then 
                                            local textSize = reaper.ImGui_CalcTextSize(ctx, visualColumnName,0,0)
                                            reaper.ImGui_SameLine(ctx, textSize)
                                            -- if reaper.ImGui_InvisibleButton(ctx, "X##"..column,xSizeW+10, xSizeH) then
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Button(), colorTransparent)
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_Text(), 0xFF0000FF)
                                            reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_ButtonHovered(), 0x880000FF)
                                            if reaper.ImGui_SmallButton(ctx, "X##" .. column) then
                                                undo_redo.commit({tableInfo, mapping})
                                                -- Every branch of the chain that used to
                                                -- be here did this, naming one column each.
                                                mapping[column_name] = nil
                                            end
                                            reaper.ImGui_PopStyleColor(ctx, 3)
                                        end

                                        -- Drag the right edge of the heading to set the
                                        -- column's width. Only Group and Title: their
                                        -- width is kept in a setting, which is what the
                                        -- drag writes, where every other column is sized
                                        -- to fit its contents and would have nowhere to
                                        -- keep a dragged width.
                                        -- reaper.ImGui_PopID(ctx)
                                                                        
                                        reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_CellBg(), colorDarkGrey)
                                    end

    
                                    function rowIsALane(row)
                                        return tableInfo[row] and tableInfo[row].isLane
                                    end
                                
                                    function isNotALane(typeColumn, row, defaultValue)
                                        if tableInfo[row] and tableInfo[row].isLane then
                                            reaper.ImGui_AlignTextToFramePadding(ctx)
                                            local value
                                            for r = row, 1, -1 do
                                                if not tableInfo[r].isLane then
                                                    value = tableInfo[r][typeColumn]
                                                    break
                                                end
                                            end
                                            if not value and defaultValue then value = defaultValue end
                                            if not value then value = "" end 
                                            reaper.ImGui_TextColored(ctx, colorGrey," " .. value)
                                        else
                                            return true
                                        end 
                                    end
                                    
                                    
                                    
                                    
                                    -- Worked out once for the whole table rather than per row: every
                                    -- row is the same height, and this reads a style var and the font.
                                    local rowHeight = tableRowHeight()
                                    -- What a cell has to come down by to sit in the middle of a row
                                    -- that has been grown. Fields are a frame tall whatever the row is,
                                    -- so without this they sit along the top of a tall row while the
                                    -- icons sit in the middle of it.
                                    local cellDrop = 0
                                    if rowHeight > 0 then
                                        cellDrop = math.floor((rowHeight - reaper.ImGui_GetFrameHeight(ctx)) / 2)
                                        if cellDrop < 0 then cellDrop = 0 end
                                    end

                                    -- Which articulations are on a button another one is
                                    -- already on. Worked out once for the whole table
                                    -- rather than once per row, and it asks the dynamic
                                    -- layers: two articulations on joined layers are never
                                    -- on screen together, so they may share a button and
                                    -- that is not a clash.
                                    local streamdeckClashes = unique_slots.conflicts(
                                        tableInfo, layerNameOf, rowIsAnArticulation)
                                    -- And the same for the keys, which is the same question
                                    -- of a different column.
                                    local keyboardClashes = unique_slots.conflicts(
                                        tableInfo, layerNameOf, rowIsAnArticulation, keyboardSlots)

                                    -- The articulation the play key plays: the row the keyboard
                                    -- is on, or the top one selected before any row has had it.
                                    -- Asked once, not once a row. It used to ask for cmd held
                                    -- and cmd not held in one breath, so it never played.
                                    local playRowByKey = not mouseOrKeyHasTriggeredArticulation
                                        and key_commands.pressed("art.play")
                                        and (focusedRow or (selectedArticulationsCountKeys or {})[1])
                                    local playTip = "Play articulation by pressing with mouse"
                                        .. (key_commands.firstText("art.play")
                                            and (", or " .. key_commands.firstText("art.play")
                                                 .. " for the selected articulation.") or ".")

                                    for row = 1, #tableInfo do
                                        
                                        --reaper.ImGui_TableNextRow(ctx) 
                                        
                                        reaper.ImGui_TableNextRow(ctx, 0, rowHeight)
                                        
                                        
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        if cellDrop > 0 then
                                            reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) + cellDrop)
                                        end
                                        reaper.ImGui_InvisibleButton(ctx, "play" .. row, tableSizes.Play ,tableSizes.Play)
                                        local isHovered = reaper.ImGui_IsItemHovered(ctx)
                                        
                                        if not mouseOrKeyHasTriggeredArticulation then 
                                            if (isHovered and reaper.ImGui_IsMouseClicked(ctx, 0)) then 
                                                sendArticulation(row, "mouse")
                                            end
                                            
                                            if playRowByKey and row == playRowByKey then
                                                sendArticulation(row, "key")
                                            end
                                        end
                                        setToolTipFunc(playTip)
                                        
                                        
                                        local color = isHovered and colorLightGrey or colorGrey
                                        if playingArticulationId and playingArticulationId == row then
                                            color = colorWhite
                                        end
                              
                                        
                                        posX, posY = reaper.ImGui_GetItemRectMin(ctx)
                                        posXFix = posX + math.ceil(tableSizes.Play/20 * 10)
                                        posYFix = posY + math.ceil(tableSizes.Play/20 * 12)
                                        
                                        reaper.ImGui_DrawList_AddCircle(draw_list, posXFix, posYFix, math.ceil(tableSizes.Play/20 * 8), color, 3, math.ceil(tableSizes.Play/20 * 2))
                                        --reaper.ImGui_DrawList_AddText(draw_list, posXFix, posYFix, colorLightGrey,row)
                                        
                                        
                                        for column = 1, columnAmount do
                                        
                                        
                                        
                                            id = row .. ":" .. column
                                            itemNumber = (row - 1) * (columnAmount) + column
                                            reaper.ImGui_TableSetColumnIndex(ctx, column)
                                            if cellDrop > 0 then
                                                reaper.ImGui_SetCursorPosY(ctx, reaper.ImGui_GetCursorPosY(ctx) + cellDrop)
                                            end
                                            columnName = mappingType[column]
                                            -- A map saved before this column was given a fill-in option
                                            -- has none for it: it starts where its header would put it.
                                            -- The "same" this fell back on matched no option, so no
                                            -- field was drawn and the cells could not be clicked.
                                            modify = modifierSettings[columnName]
                                                or features.startingModifier(columnName) or "Same"
                                            --modify = tableInfo[row][columnName .. "Type"] and tableInfo[row][columnName .. "Type"] or "Same"
                                            if columnName == "Title" then 
                                                -- The colour box sits beside the name it colours rather
                                                -- than in a column of its own, so the field gives up the
                                                -- room for it and the column was widened by the same
                                                -- amount. Nothing is given up while colours are off.
                                                local showSwatch = mapping and mapping.Color
                                                reaper.ImGui_SetNextItemWidth(ctx,
                                                    tableSizes.Title - (showSwatch and articulationColorSpace() or 0))
                                                --if isNotALane(columnName, row) then
                                                    if modify == "Same" then
                                                        modifyIncrement(id, columnName, row, column, true, true)
                                                    elseif modify == "Increment" then
                                                        modifyIncrement(id, columnName, row, column, false, true)
                                                    end
                                                --end
                                                if showSwatch and not tableInfo[row].isLane then
                                                    articulationColorSwatch(id, row)
                                                end
                                                
                                                dropFiles("articulation", row)
                                            elseif columnName == "Group" then
                                                -- The group's colour box sits beside the name it
                                                -- colours, the same way the articulation's does, so
                                                -- the field gives up exactly the room it takes.
                                                local showGroupSwatch = mapping and mapping.GroupColor
                                                reaper.ImGui_SetNextItemWidth(ctx,
                                                    tableSizes.Group - (showGroupSwatch and articulationColorSpace() or 0))
                                                --if isNotALane(columnName, row) then
                                                    if modify == "Same" then
                                                        modifyIncrement(id, columnName, row, column, true, true)
                                                    elseif modify == "Increment" then
                                                        modifyIncrement(id, columnName, row, column, false, true)
                                                    end
                                                --end
                                                if showGroupSwatch and not tableInfo[row].isLane then
                                                    groupColorSwatch(id, row)
                                                end
                                            elseif columnName == "Layer" then
                                                
                                                -- we insert color picker before to ensure navigation works
                                                --if not tableInfo[row] then tableInfo[row] = {} end
                                                --if not tableInfo[row][columnName] then tableInfo[row][columnName] = 1 end
                                                
                                                --reaper.ShowConsoleMsg(tableSizes.Layer .. "\n")
                                                reaper.ImGui_SetNextItemWidth(ctx, tableSizes.Layer - layerSwatchSpace())
                                                --if isNotALane(columnName, row, 1) then 
                                                    
                                                    if not tableInfo[row] then tableInfo[row] = {} end
                                                    local layerNumber = tonumber(tableInfo[row][columnName]) or 1 
                                                    
                                                    if not layerInfo then layerInfo = {} end
                                                    if not layerInfo[layerNumber] then layerInfo[layerNumber] = {} end
                                                    local layerName = layerInfo[layerNumber].name or layerNumber
                                                    
                                                    modifyLayerName(id, row, column)

                                                    -- Read again: a name typed into the field moves the
                                                    -- rows there and then, so this row's layer need not
                                                    -- be the one the cell started out drawing.
                                                    layerNumber = tonumber(tableInfo[row][columnName]) or layerNumber

                                                    -- Asked after the name has been typed, not before:
                                                    -- the name is what decides which set the layer is in,
                                                    -- and the set is what the colour follows. Read first,
                                                    -- the box showed the colour the layer had before the
                                                    -- keystroke.
                                                    local layerColor = layerColorFor(layerNumber)

                                                    -- The NAME is the cell's field: asked before
                                                    -- the box below takes the cursor, and given the
                                                    -- focus when an arrow asks for the cell. See
                                                    -- cellFieldIsHere.
                                                    cellFieldIsHere()

                                                    local _, fieldHeight = reaper.ImGui_GetItemRectSize(ctx)
                                                    -- A map told to carry no layer colours has no box
                                                    -- here. The field was given the room back above, so
                                                    -- the name has the whole cell rather than leaving a
                                                    -- gap where the box used to be; the settings behind
                                                    -- the box are on the Dynamic layers tab as well, so
                                                    -- nothing is only reachable from here.
                                                    if layerColorsOn() then

                                                    -- The box is drawn, not laid out, so it takes up no
                                                    -- room of its own and the column -- which sizes itself
                                                    -- to the widest item in it -- stopped at the end of the
                                                    -- field, leaving the box hanging over the next column.
                                                    -- This claims the space it is drawn in.
                                                    --
                                                    -- An InvisibleButton rather than a Dummy, so that ImGui
                                                    -- decides whether the box is hovered: the rectangle
                                                    -- test this used instead answered yes wherever the
                                                    -- pointer was, and the box could be reached through
                                                    -- anything drawn over the table.
                                                    reaper.ImGui_SameLine(ctx, 0, 0)
                                                    reaper.ImGui_InvisibleButton(ctx, "##layerBox" .. id, 20, fieldHeight)
                                                    local bx, by = reaper.ImGui_GetItemRectMin(ctx)
                                                    local bx2, by2 = reaper.ImGui_GetItemRectMax(ctx)
                                                    local size = 16
                                                    local posX = bx2 - size
                                                    local posY = by + math.floor((by2 - by - size) / 2)
                                                    local posX2 = posX + size
                                                    local posY2 = posY + size
    
                                                    reaper.ImGui_DrawList_AddRectFilled(draw_list, posX, posY, posX2, posY2, layerColor, 4)
                                                    if reaper.ImGui_IsItemClicked(ctx) then 
                                                        reaper.ImGui_OpenPopup(ctx, "layerSettings" .. id)
                                                    end
                                                    
                                                    layerSettingsPopup(id, layerNumber)
                                                    end
                                                
                                                --end
                                                
                                                
                                            
                                            else
                                                renderCellEditor(id, columnName, row, column, streamdeckClashes, keyboardClashes)
                                            end
                                            -- elseif column > 3 then 
                                            --  reaper.ImGui_SetNextItemWidth(ctx,90)
                                            -- reaper.ImGui_InputText(ctx, "##"..id, nil,reaper.ImGui_InputTextFlags_CharsDecimal() | reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                            -- end 
        
                                            if setFocus then 
                                                if not setFocus or setFocus == itemNumber then
                                                --reaper.ShowConsoleMsg(setFocus .. " - " .. tostring(adjust) .. "\n")
                                                    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                                                    if adjust then
                                                        reaper.ImGui_SetKeyboardFocusHere(ctx, -1)
                                                        
                                                        adjust = nil
                                                    end
                                                    setFocus = nil
                                                end
                                            end
                                            
                                            
        
                                            function addRemoveToSelection(newKey)
                                                if setFocusOnNewMapping then
                                                    setFocusOnNewMapping = nil
                                                elseif moveRow then
                                                    moveRow = nil
                                                elseif not lastSelectedRow then
                                                    selectedArticulations[newKey] = true
                                                elseif toggleSelectArticulationRow then
                                                    selectedArticulations[newKey] = not selectedArticulations[newKey]
                                                    toggleSelectArticulationRow = false
                                                elseif toggleSelectMouse then
                                                    if mouseRelease then
                                                        if lastSelectedRow == newKey then
                                                            selectedArticulations[newKey] = not selectedArticulations[newKey]
                                                        end
                                                        toggleSelectMouse = false
                                                    end
                                                elseif lastSelectedRow ~= newKey then
                                                    if ctrl and alt then
                                                    elseif cmd and not addNewArticulation then
                                                        selectedArticulations[newKey] = not selectedArticulations[newKey]
                                                    elseif shift then
                                                        if tab then
                                                            if not selectedArticulations[newKey] then
                                                                selectedArticulations[lastSelectedRow] = false
                                                                selectedArticulations[newKey] = true
                                                            end
                                                        else
                                                            if lastSelectedRow > newKey then
                                                                for k = newKey, lastSelectedRow do
                                                                    selectedArticulations[k] = true
                                                                end
                                                            else
                                                                for k = lastSelectedRow, newKey do
                                                                    selectedArticulations[k] = true
                                                                end
                                                            end
                                                        end
                                                    else 
                                                        if tab and selectedArticulations[newKey] then
                                                            -- We do nothing as we want the current articulations to be selected
                                                        else
                                                            selectedArticulations = {}
                                                            selectedArticulations[newKey] = true
                                                            -- if adding multiple new articulations, then select all of them
                                                            -- BUG: The above seems to not work
                                                            if newRowsAmount then
                                                                for k = newKey + 1, newKey +
                                                                    newRowsAmount do
                                                                    selectedArticulations[k] = true
                                                                end
                                                                newRowsAmount = false
                                                            end
                                                            
                                                            addNewArticulation = nil
                                                        end
                                                    end
                                                end
                                                
        
                                                local sortedKeys = {}
                                                for key, value in pairs(selectedArticulations) do
                                                    if value then
                                                        table.insert(sortedKeys, key)
                                                    end
                                                end
                                                table.sort(sortedKeys)
                                                selectedArticulationsCountKeys = {}
                                                for counter, rowKey in pairs(sortedKeys) do
                                                    selectedArticulations[rowKey] = counter
                                                    selectedArticulationsCountKeys[counter] = rowKey
                                                end
        
                                                for rowKey, i in pairs(selectedArticulations) do
                                                    if i == 1 then
                                                        firstSelectedArticulation = rowKey -- used for velocity
                                                    elseif rowKey == focusedRow then
                                                        focusedArticulationRelative = i -- used for velocity
                                                    end
                                                end
        
                                                if #sortedKeys == 0 then
                                                    selectedArticulations[focusedRow] = 1
                                                    --#selectedArticulationsCountKeys = 1
                                                else
                                                    --#selectedArticulationsCountKeys = #sortedKeys
                                                end
                                                if focusedRow and focusedColumn then
                                                    if tableInfo[mappingType[focusedColumn]] and tableInfo[focusedRow][mappingType[focusedColumn]] then
                                                        currentString = tableInfo[focusedRow][mappingType[focusedColumn]]
                                                    end
                                                end
                                            end
        
                                            -- Which item's focus selects the row.
                                            --
                                            -- IsItemFocused answers for the LAST item put
                                            -- in the cell, and several cells end with a
                                            -- box drawn beside their field -- the layer's
                                            -- colour, the articulation's, the group's.
                                            -- Asking the box got two things wrong: clicking
                                            -- the field next to it did not select the row,
                                            -- because the box is an InvisibleButton and is
                                            -- never focused; and dismissing the box's popup
                                            -- by clicking away gave the box the focus back,
                                            -- which selected the row nobody had clicked.
                                            --
                                            -- So a box records whether the field it sits
                                            -- beside had the focus -- cellFieldIsHere, which
                                            -- also hands that field the focus when an arrow
                                            -- asks for the cell -- and that is the answer
                                            -- where there is one.
                                            local focusedHere = cellFieldFocused
                                            if focusedHere == nil then
                                                focusedHere = reaper.ImGui_IsItemFocused(ctx)
                                            end
                                            cellFieldFocused = nil
                                            if focusedHere then 
                                                focusedItem = itemNumber
                                                focusedRow = row
                                                focusedColumn = column
                                                focusedColumnName = mappingType[focusedColumn]
                                                addRemoveToSelection(focusedRow)
                                                lastSelectedRow = focusedRow
                                                lastSelectedItem = focusedItem -- probably not used
                                            end
                                            
                                            
        
                                            if setFocusOnNewMapping then
                                                if focusedRow == row and setFocusOnNewMapping == mappingType[column + 1] then
                                                    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                                                    reaper.ImGui_SetKeyboardFocusHere(ctx, -1)
                                                end
                                            end
        
                                            if selectedArticulations[row] then
                                                reaper.ImGui_TableSetBgColor(ctx, reaper.ImGui_TableBgTarget_CellBg(), 0x4d4db366)
                                            end
                                        end
        
                                    end
                                    reaper.ImGui_PopStyleColor(ctx)
                                    
                                    tableEndPosY = reaper.ImGui_GetCursorPosY(ctx) 
                                    reaper.ImGui_EndTable(ctx)

                                    -- Letting go, handled here rather than in the heading
                                    -- being dragged: a column removed mid-drag takes its
                                    -- own heading with it, and the drag would never end.
                                    if resizingColumn and not reaper.ImGui_IsMouseDown(ctx, reaper.ImGui_MouseButton_Left()) then
                                        local setting = features.widthSetting(resizingColumn)
                                        if setting and appSettings[setting] then
                                            appSettings[setting] = math.floor(appSettings[setting] + 0.5)
                                            saveAppSettings()
                                        end
                                        resizingColumn = nil
                                    end
                                end
                              reaper.ImGui_EndChild(ctx)
                            end 
                        else
                            tableHeight = 0
                            --reaper.ShowConsoleMsg("hej\n")
                            --tableEndPosY = reaper.ImGui_GetCursorPosY(ctx) 
                        end
                        
                        reaper.ImGui_SameLine(ctx)
                        tableWidthFromTable = reaper.ImGui_GetCursorPosX(ctx)
                        --tableWidth = reaper.ImGui_GetCursorPosX(ctx)
                        reaper.ImGui_NewLine(ctx)

                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc(key_commands.useText("tab.mappings", "select tab"))
                    end

                    ----------------------------------------------------------------------
                    -------------------------NEW TAB--------------------------------------
                    ----------------------------------------------------------------------
                    
                    openSettingsTab = key_commands.pressed("tab.settings")
                    settingsTabFlag = openSettingsTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Instrument Settings',openSettingsTab, settingsTabFlag) then
                        setToolTipFunc(key_commands.useText("tab.settings", "select tab"))
                        scriptShared = false

                        local childSizeW = windowW - 16
                        if reaper.ImGui_BeginChild(ctx, "instrument settings", childSizeW, windowH - reaper.ImGui_GetCursorPosY(ctx) - (bottomRowSpace() + 8)) then 
                            local width = 200
                            

                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Instrument settings')
                            
                            
                            reaper.ImGui_SetNextItemWidth(ctx, width)
                            _, instrumentSettings.globalTranspose = reaper.ImGui_SliderInt(ctx, "Global transpose", instrumentSettings.globalTranspose or 0, -48, 48)
                            setToolTipFunc("Transpose playing notes globally.\nArticulation notes are not affected")
                            

                            _, instrumentSettings.useFilterInputChannel = reaper.ImGui_Checkbox(ctx, "Use input midi bus and channel filter", instrumentSettings.useFilterInputChannel)
                            setToolTipFunc("To make the articulation script simpler, you need to activate filter channel in order to use it")
                            if instrumentSettings.useFilterInputChannel then 
                                reaper.ImGui_SetNextItemWidth(ctx, width)
                                _, instrumentSettings.filterInputBus = reaper.ImGui_SliderInt(ctx, "Filter bus to", instrumentSettings.filterInputBus or 0, 0, 16)
                                setToolTipFunc("Filter to a specific midi bus and let everything else pass through.\nYou might want to leave this as 0, and then set the filter bus when loading the scripts\n0 = off")
                                
                                reaper.ImGui_SetNextItemWidth(ctx, width)
                                _, instrumentSettings.filterInputChannel = reaper.ImGui_SliderInt(ctx, "Filter channel to", instrumentSettings.filterInputChannel or 0, 0, 16)
                                setToolTipFunc("Filter input channel to a specific midi channel and let everything else pass through.\nYou might want to leave this as 0, and then set the filter channel when loading the scripts\n0 = off")                                
                            end
                            
                            
                            reaper.ImGui_SetNextItemWidth(ctx, width)
                            _, instrumentSettings.forceChannel = reaper.ImGui_SliderInt(ctx, "Force channel", instrumentSettings.forceChannel or 0, 0, 16)
                            setToolTipFunc("Force output to a specific midi channel.\nThis overwrites any channel settings in the mappings page.\n0 = off")
                            
                            
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Instrument performance')
                            
                            if instrumentSettings.sustainPedalForcesLegato == nil then instrumentSettings.sustainPedalForcesLegato = true end 
                            _, instrumentSettings.sustainPedalForcesLegato = reaper.ImGui_Checkbox(ctx, "Sustain pedal forces legato", instrumentSettings.sustainPedalForcesLegato)
                            setToolTipFunc("This is useful for instruments like Cinematic Studio Series, that will consider notes with large space a legato line when sustain pedal (CC64) is pressed.\nOnly relevant when using position filter")
                            
                            
                             
                            if instrumentSettings.maxLegatoSpacingInMiliseconds == nil then instrumentSettings.maxLegatoSpacingInMiliseconds = 1 end
                            reaper.ImGui_SetNextItemWidth(ctx, width)
                            _, instrumentSettings.maxLegatoSpacingInMiliseconds = reaper.ImGui_SliderInt(ctx, "Max time to reset legato", instrumentSettings.maxLegatoSpacingInMiliseconds, 1, 2000)
                            setToolTipFunc("Some instruments register legato even when notes are not connected.\nYou can obtain this behavior by setting this value higher")
                             
                            _, instrumentSettings.enableSustainPedalOnRepeatedNotes = reaper.ImGui_Checkbox(ctx, "Enable Sustain pedal on repeated notes", instrumentSettings.enableSustainPedalOnRepeatedNotes)
                            setToolTipFunc("This is useful for instruments like Cinematic Studio Series, that triggers a repeat sample when sustain pedal (CC64) is pressed")
                            
                            
                            
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Track settings')
                            
                            
                            _, instrumentSettings.addKeyswitchNamesToPianoRoll = reaper.ImGui_Checkbox(ctx, "Add keyswitch names to piano roll keys", instrumentSettings.addKeyswitchNamesToPianoRoll)
                            setToolTipFunc("Show key switch names on the piano roll keys.\nThis will only show for keyswitches that uses a single keyswitch")
                            
                            reaper.ImGui_Indent(ctx)
                            if instrumentSettings.addKeyswitchNamesToPianoRoll then
                                _, instrumentSettings.addKeyswitchNamesToPianoRollOnlyUseTitle = reaper.ImGui_Checkbox(ctx, "Only use title", instrumentSettings.addKeyswitchNamesToPianoRollOnlyUseTitle)
                                setToolTipFunc("For simpler names, only use the Title and not include group on the piano roll keys") 
                             
                                _, instrumentSettings.addKeyswitchNamesOverwriteAllNotes = reaper.ImGui_Checkbox(ctx, "Overwrite all piano roll keys", instrumentSettings.addKeyswitchNamesOverwriteAllNotes)
                                setToolTipFunc("Overwrite all key names on the piano roll")
                            end
                            reaper.ImGui_Unindent(ctx)
                            
                            --if instrumentSettings.addCCNamesToTrack == nil then instrumentSettings.addCCNamesToTrack = true end 
                            _, instrumentSettings.addCCNamesToTrack = reaper.ImGui_Checkbox(ctx, "Add CC names to track", instrumentSettings.addCCNamesToTrack)
                            setToolTipFunc("Show specific names on CC lanes in the piano roll")
                            
                            if instrumentSettings.addCCNamesToTrack then
                                
                                if not instrumentSettings.ccNamesOnTrack then instrumentSettings.ccNamesOnTrack = {} end
                                tableFlags = reaper.ImGui_TableFlags_ScrollY() |
                                                --reaper.ImGui_TableFlags_ScrollX() |
                                                reaper.ImGui_TableFlags_NoHostExtendX() |
                                                reaper.ImGui_TableFlags_RowBg() |
                                                reaper.ImGui_TableFlags_Borders() 
                                                 --| reaper.ImGui_TableFlags_ScrollY()      
                                                                
                                                                --ImGui.TableFlags_BordersOuter |
                                                                --ImGui.TableFlags_BordersV     |
                                if reaper.ImGui_BeginTable(ctx, 'table3', 2, tableFlags, 500, 160) then --, tableWidth - 10, windowH - tableY - 40) then -- ,reaper.ImGui_GetTextLineHeightWithSpacing(ctx) * 20) then 
                                    reaper.ImGui_TableSetupColumn(ctx, "CC", reaper.ImGui_TableColumnFlags_WidthFixed(), 30)
                                    reaper.ImGui_TableSetupColumn(ctx, "Name", reaper.ImGui_TableColumnFlags_WidthFixed())
                                    reaper.ImGui_TableHeadersRow(ctx)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), 0)
                                
                                    for n = 0, 127 do
                                        reaper.ImGui_TableNextRow(ctx)
                                        
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        reaper.ImGui_Text(ctx, n)
                                        reaper.ImGui_TableSetColumnIndex(ctx, 1)
                                        reaper.ImGui_SetNextItemWidth(ctx, 110)
                                        ret, stringInput = reaper.ImGui_InputText(ctx, "##ccnaming" .. n,  instrumentSettings.ccNamesOnTrack[n], reaper.ImGui_InputTextFlags_AutoSelectAll()) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                        if ret then 
                                            instrumentSettings.ccNamesOnTrack[n] = stringInput
                                        end
                                        
                                    end
                                    
                                    reaper.ImGui_PopStyleColor(ctx)
                                    
                                  reaper.ImGui_EndTable(ctx)
                                end
                                
                            end
                            
                            
                            
                            
                            
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Script settings')                                
                            
                            if instrumentSettings.recognizeArticulationsKeyswitches == nil then instrumentSettings.recognizeArticulationsKeyswitches = true end
                            
                            _, instrumentSettings.recognizeArticulationsKeyswitches = reaper.ImGui_Checkbox(ctx, "Recognize articulation triggers", instrumentSettings.recognizeArticulationsKeyswitches)
                            setToolTipFunc("If you want to the script to update when pressing articulations keyswitches or CC's manually")
                            
                            --reaper.ImGui_Indent(ctx)
                               -- _, instrumentSettings.organizeGroupsInFolders = reaper.ImGui_Checkbox(ctx, "Organize Groups with header in list overview surface", instrumentSettings.organizeGroupsInFolders)
                               -- setToolTipFunc("Enabling this will use Groups only on the surfaces, and not as notation data.\nYou can use this for organizing, but without making notation data longer")
                            --reaper.ImGui_Unindent(ctx)

                            _, instrumentSettings.onlyUseGroupsVisually = reaper.ImGui_Checkbox(ctx, "Only use Groups visually and not in note names", instrumentSettings.onlyUseGroupsVisually)
                            setToolTipFunc("Enabling this will use Groups only on the surfaces, and not as notation data.\nYou can use this for organizing, but without making notation data longer")

                            -- On unless this map says otherwise: most maps are articulations
                            -- of one instrument, where the length of a note is a fair way to
                            -- choose between them. A map of mutes or of mic positions is not,
                            -- and this is where it says so once instead of on every track it
                            -- is put on.
                            if instrumentSettings.autoArticulation == nil then instrumentSettings.autoArticulation = true end
                            _, instrumentSettings.autoArticulation = reaper.ImGui_Checkbox(ctx, "Auto articulation", instrumentSettings.autoArticulation)
                            setToolTipFunc("Let a note be given the articulation its length calls for:\n" ..
                                "the short one for a short note, the long one for a long one.\n\n" ..
                                "The AA column says which articulation is which, and the\n" ..
                                "surface's own Auto articulation switch has to be on as well.\n" ..
                                "A single track can overrule both, from that switch's menu.")
                            

                            if instrumentSettings.usePDC == nil then instrumentSettings.usePDC = true end                             
                            _, instrumentSettings.usePDC = reaper.ImGui_Checkbox(ctx, "Use PDC", instrumentSettings.usePDC)
                            setToolTipFunc("Use script PDC timer delay instead of Track's media playback offset.\nThis option is only relevant if you script contains Delay")

                            -- What the script's own switch of the same name starts on. Read
                            -- as "on only if set", so a map saved before it existed is shown
                            -- -- and generated -- off, as it always played, and only a click
                            -- writes the setting into the map.
                            local moveChanged, moveNoteOff = reaper.ImGui_Checkbox(ctx, "Move note off with negative delay",
                                instrumentSettings.moveNoteOffWithDelay == true)
                            if moveChanged then instrumentSettings.moveNoteOffWithDelay = moveNoteOff end
                            setToolTipFunc("A note its Negative Delay sends early stops that much earlier too,\n" ..
                                "so the whole note moves and keeps the length it was written at.\n" ..
                                "Off, it stops where it is written, and is longer by the delay.\n\n" ..
                                "Where the next note starts before this one ends, as in a legato,\n" ..
                                "this one keeps the overlap you wrote, so the legato still connects.\n\n" ..
                                "The script has a switch of its own; this is what it starts on.\n" ..
                                "This option is only relevant if your script contains Delay.")

                            -- "Drop PDC when a note has no articulation" was here. It
                            -- dropped PDC for a bare note to undo the early arrival PDC had
                            -- given it, but PDC only drops at the next block, so the note
                            -- sounded early anyway and REAPER delivered it again at its real
                            -- position once pdc_delay changed. The marker below answers the
                            -- same question properly -- it knows what was played and what
                            -- came off the timeline -- so that is the only answer offered.
                            -- Left commented, and its slider is written out commented too,
                            -- so no slider is renumbered.
                            --[[
                            -- Two answers to the same question, so only one of them is
                            -- live at a time: what should happen to a note that carries no
                            -- articulation. The script treats such a note as played rather
                            -- than played back and sends it straight out, but PDC has
                            -- already pulled its arrival earlier, so it lands early.
                            if instrumentSettings.pdcOffWithoutArticulation == nil then instrumentSettings.pdcOffWithoutArticulation = false end
                            -- Both of these answer a question that only arises because PDC
                            -- has moved a note's arrival, so neither means anything with
                            -- PDC switched off.
                            local pdcOff = instrumentSettings.usePDC == false
                            -- Indented, because they belong to the checkbox above and mean
                            -- nothing without it.
                            reaper.ImGui_Indent(ctx)
                            if pdcOff then reaper.ImGui_BeginDisabled(ctx, true) end
                            local markerOn = instrumentSettings.useLiveMidiMarker == true
                            if markerOn then reaper.ImGui_BeginDisabled(ctx, true) end
                            _, instrumentSettings.pdcOffWithoutArticulation = reaper.ImGui_Checkbox(ctx, "Drop PDC when a note has no articulation", instrumentSettings.pdcOffWithoutArticulation)
                            if markerOn then reaper.ImGui_EndDisabled(ctx) end
                            setToolTipFunc(markerOn
                                and "Not needed while the live MIDI marker is used: a note off the timeline is recognised as one and put back by the script instead."
                                or "A note with no articulation is sent out the moment it arrives, but PDC has already moved that arrival earlier, so the note plays early.\nThis drops PDC while that is the case.\n\nWhere articulated and unarticulated notes are mixed, PDC then changes once per note and always a note late. Use the live MIDI marker instead for those.")
                            ]]
                            -- Not indented under Use PDC any more, and not disabled with
                            -- it: telling a played note from one off the timeline is also
                            -- what "Stay on last selected articulation" rests on, and that
                            -- has nothing to do with PDC. A map with PDC off still wants
                            -- the marker, and could not ask for one.
                            local markerChanged
                            markerChanged, instrumentSettings.useLiveMidiMarker = reaper.ImGui_Checkbox(ctx, "Use JSFX on input FX to register MIDI input", instrumentSettings.useLiveMidiMarker)
                            setToolTipFunc("Adds a small effect to the track's INPUT FX chain that notes what is actually played.\nInput FX never see the track's own items, so the script can tell a live note from one off the timeline instead of guessing.\n\nTwo things rest on knowing which it is:\n\n\226\128\162 A live note goes straight out with no added latency, while a note off the timeline is put back where it was written.\n\226\128\162 \"Stay on last selected articulation\" works either way, and the marker makes it exact. Without it, a note on the timeline that carries no articulation of its own is taken for one you played, so it plays your choice. With the marker it is known for what it is and the recording keeps what it says.\n\nThe effect is added for you when the script is assigned to a track.")

                            if instrumentSettings.usePDC == nil then instrumentSettings.usePDC = true end
                            -- On unless the map says otherwise, as the generator reads it: a
                            -- map saved before the default changed, with nothing written,
                            -- is shown -- and sent -- on.
                            if instrumentSettings.triggerArticulationOnEveryNote == nil then instrumentSettings.triggerArticulationOnEveryNote = true end
                            _, instrumentSettings.triggerArticulationOnEveryNote = reaper.ImGui_Checkbox(ctx, "Trigger articulation on every note", instrumentSettings.triggerArticulationOnEveryNote)
                            setToolTipFunc("Send the articulation's switches with every note, not only when the\n" ..
                                "articulation changes. A held keyswitch is held for every note either way.")
                            
                            
                            -- Which position a generated script's own display starts on.
                            -- A negative delay is the attack, so a note is only really heard
                            -- once it reaches the position it was written at. The script
                            -- carries a slider of its own; this sets where that starts.
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, "Show articulation on the script's display at")
                            if instrumentSettings.showArticulationAt == nil then
                                instrumentSettings.showArticulationAt = default_settings.InstrumentSettings.showArticulationAt
                            end
                            local displayPositions = { "Original position", "Play position" }
                            for i, position in ipairs(displayPositions) do
                                if reaper.ImGui_RadioButton(ctx, position .. "##showArticulationAt",
                                        instrumentSettings.showArticulationAt == position) then
                                    instrumentSettings.showArticulationAt = position
                                end
                                setToolTipFunc(position == "Original position"
                                    and "Where the note is written. A negative delay is the attack, so the note is only really heard once it reaches that position."
                                    or "The moment the note leaves the script. An articulation asking for less delay than the track carries is held back, so its text would change before the note is heard.")
                                if i < #displayPositions then reaper.ImGui_SameLine(ctx) end
                            end

                            -- Hidden for now: the full negative delay is always used. Left
                            -- here commented so it can come back, and the generator writes
                            -- its slider out commented too, so no slider is renumbered.
                            --[[
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_TextColored(ctx, 0x777777FF, "Negative delay when start playing too close to note with delay")
                            if instrumentSettings.onlyDelayPrePlayAmount == nil then instrumentSettings.onlyDelayPrePlayAmount = "Off" end 
                            local selectionTypes = {"Full negative delay", "Use playstart to note, amount", "Do not delay"}
                            for i, s in ipairs(selectionTypes) do
                                if reaper.ImGui_RadioButton(ctx, s, instrumentSettings.onlyDelayPrePlayAmount== s) then
                                    instrumentSettings.onlyDelayPrePlayAmount = s
                                end
                                setToolTipFunc("If your articulation is using Negative Delay, and you play closer to the note than the negative delay, choose what amount should delay.\nThis option is only relevant if you script contains Delay. This also affects rendering if there's no 'pre-roll' before notes with negative delay")
                                if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end                                
                            end
                            ]]
                            
                            
                            reaper.ImGui_NewLine(ctx)
                            
                            
                            
                            reaper.ImGui_TextColored(ctx, 0x777777FF, 'Realtime / Articulation triggers')
                            
                            local alreadyHaveChannel
                            local alreadyHaveVelocity
                            if instrumentSettings.realtimeTrigger then 
                                for i, c in ipairs(instrumentSettings.realtimeTrigger) do
                                    if c[1] == "Channel" then
                                        alreadyHaveChannel = true
                                    elseif c[1] == "Velocity" then
                                        alreadyHaveVelocity = true
                                    end
                                end
                            end
                            
                            buttonsData = {{
                            name = "Controller", triggerName = "CC realtime", command = "realtime.controller", buttonType = "popup",
                            tip = "Send a CC switch on realtime / articulation playing"
                            },{
                            name = "Note", triggerName = "Note realtime", command = "realtime.note", buttonType = "multi",
                            tip = "Send a note keyswitch on realtime / articulation playing"
                            },{
                            name = "Velocity", command = "realtime.velocity", triggerName = "Velocity realtime", buttonType = "multi",
                            tip = "Make notes a specific velocity on realtime / articulation playing", disabled = alreadyHaveVelocity,
                            },{
                            name = "Channel", command = "realtime.channel", triggerName = "Channel realtime", buttonType = "multi",
                            tip = "Set global channel on realtime / articulation playing", disabled = alreadyHaveChannel,
                            }}
                            
                            for _, data in ipairs(buttonsData) do
                                createMappingButton(data) 
                                tipTable[data.triggerName] = data.tip
                            end
                            
                            if not instrumentSettings.realtimeTrigger then instrumentSettings.realtimeTrigger = {} end
                            
                            local rowAmount = #instrumentSettings.realtimeTrigger + 1
                            
                            
                            --if reaper.ImGui_BeginChild(ctx, "tablechild", 400, 30 * rowAmount) then
                                tableFlags = --reaper.ImGui_TableFlags_ScrollY() |
                                                --reaper.ImGui_TableFlags_ScrollX() |
                                                reaper.ImGui_TableFlags_NoHostExtendX() |
                                                reaper.ImGui_TableFlags_RowBg() |
                                                reaper.ImGui_TableFlags_Borders()
                                if reaper.ImGui_BeginTable(ctx, 'table2', 4, tableFlags, 600) then --, tableWidth - 10, windowH - tableY - 40) then -- ,reaper.ImGui_GetTextLineHeightWithSpacing(ctx) * 20) then
                                    reaper.ImGui_TableSetupScrollFreeze(ctx, 1, 1)
                                    -- Display headers so we can inspect their interaction with borders.
                                    -- (Headers are not the main purpose of this section of the demo, so we are not elaborating on them too much. See other sections for details)
                                
                                    reaper.ImGui_TableSetupColumn(ctx, "Type", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                    reaper.ImGui_TableSetupColumn(ctx, "Number", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                    reaper.ImGui_TableSetupColumn(ctx, "Realtime", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                    reaper.ImGui_TableSetupColumn(ctx, "Articulation", reaper.ImGui_TableColumnFlags_WidthFixed(), 120)
                                
                                    reaper.ImGui_TableHeadersRow(ctx)
                                    reaper.ImGui_PushStyleColor(ctx, reaper.ImGui_Col_FrameBg(), 0)
                                
                                    -- reaper.ImGui_TableHeadersRow(ctx)
                                    -- Instead of calling TableHeadersRow() we'll submit custom headers ourselves
                                    --reaper.ImGui_TableNextRow(ctx, reaper.ImGui_TableRowFlags_Headers())
                                
                                    --for column = 1, 3 do
                                    --    reaper.ImGui_TableSetColumnIndex(ctx, column - 1) 
                                    --end
                                    for n, t in ipairs(instrumentSettings.realtimeTrigger) do
                                        reaper.ImGui_TableNextRow(ctx)
                                        
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        if reaper.ImGui_Button(ctx, t[1] .. "##realtime" .. n .. ":0") then
                                            table.remove(instrumentSettings.realtimeTrigger, n)
                                        end
                                        
                                        
                                        for i = 1, 3 do
                                            local id = "##realtime" .. n .. ":" .. i
                                            reaper.ImGui_TableSetColumnIndex(ctx, i)
                                            reaper.ImGui_SetNextItemWidth(ctx, 112)
                                            if (t[1] == "Channel" or t[1] == "Velocity") and i == 1 then
                                            elseif t[1] == "Note" and i == 1 then
                                            
                                                if instrumentSettings.realtimeTrigger[n] and instrumentSettings.realtimeTrigger[n][i+1] then
                                                    title = instrumentSettings.realtimeTrigger[n][i+1]
                                                else
                                                    title = ""
                                                end  
                                                
                                                visualTitle = allNoteValuesMap[title] -- Only using sharps
                                                 
                                                parenteseTitle = ""
                                                if not visualTitle then 
                                                else
                                                    parenteseTitle = "(" .. visualTitle .. ")"
                                                end
                                                
                                                ret, stringInput = reaper.ImGui_InputText(ctx, "##" .. id, visualTitle, reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsUppercase() | reaper.ImGui_InputTextFlags_CallbackEdit(), filterFunction4Characters) -- ,reaper.ImGui_InputTextFlags_EnterReturnsTrue())
                                                
                                                --if column == focusedColumn and row == focusedRow then
                                                    if ret and stringInput then  
                                                        if stringInput ~= title then 
                                                            if title and tonumber(stringInput) then
                                                                local stringSize = reaper.ImGui_CalcTextSize(ctx, stringInput, 0,0)
                                                                reaper.ImGui_SameLine(ctx, stringSize + 8)
                                                                reaper.ImGui_TextColored(ctx,colorGrey, parenteseTitle)
                                                            end
                                                        
                                                        end
                                                    end
                                                --end
                                                
                                                if ret then
                                                    if tonumber(stringInput) ~= nil and
                                                        allNoteValuesMap[tonumber(stringInput)] then
                                                        startNote = tonumber(stringInput)
                                                    elseif noteNameValues[stringInput] then
                                                        startNote = tonumber(noteNameValues[stringInput])
                                                    else
                                                        startNote = nil
                                                    end                                                   
                                                    
                                                    instrumentSettings.realtimeTrigger[n][i+1] = tonumber(startNote)                                                    
                                                end
                                            else
                                                newInput, inputString = reaper.ImGui_InputText(ctx, id, t[ i + 1], reaper.ImGui_InputTextFlags_AutoSelectAll() | reaper.ImGui_InputTextFlags_CharsDecimal())
                                                -- Taken only as a whole number in range, and as it is typed.
                                                -- CharsDecimal lets "-", "." and the like through, which are no
                                                -- number at all while they are typed: compared as one, the
                                                -- Creator stopped with an error. A channel goes to 16, where
                                                -- everything else goes to 127 -- 0 is none, as the script reads it.
                                                local typed = newInput and tonumber(inputString)
                                                local most = t[1] == "Channel" and 16 or 127
                                                if newInput and inputString == "" then
                                                    instrumentSettings.realtimeTrigger[n][i + 1] = nil
                                                elseif typed and typed == math.floor(typed) and typed >= 0 and typed <= most then
                                                    instrumentSettings.realtimeTrigger[n][i + 1] = math.tointeger(typed) or typed
                                                end
                                            end
                                        end
                                        
                                    end
                                    
                                    reaper.ImGui_PopStyleColor(ctx)
                                    
                                  reaper.ImGui_EndTable(ctx)
                                end

                                reaper.ImGui_NewLine(ctx)
                                -- What a new articulation script starts with. "Instruments" was
                                -- never what these are -- an instrument is the plugin the script
                                -- plays -- and the word made the button look like it belonged to
                                -- the instrument on the track.
                                --
                                -- Saved under the name the Creator reads back. It was written
                                -- under "instrumentSettings" and read as "InstrumentSettings", so
                                -- pressing this changed nothing a new script would see. What is
                                -- saved is these settings only: the Sharing tab's vendor, product,
                                -- patch and info belong to one script and are kept out of the
                                -- default, which default_settings.notDefaulted says why.
                                if reaper.ImGui_Button(ctx, "Save as default for new articulation scripts##scriptsettings") then
                                    default_settings.saveSettings("InstrumentSettings", instrumentSettings)
                                end
                                setToolTipFunc("You can change what a new articulation script starts with, by clicking this button. The Sharing info - vendor, product, patch - is not included")
                                --if reaper.ImGui_Button(ctx, "Clear realtime triggers") then
                                --    instrumentSettings.realtimeTrigger = {}
                                --end
                            reaper.ImGui_EndChild(ctx)
                        end
                        
                            
                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc(key_commands.useText("tab.settings", "select tab"))
                    end  

                    ----------------------------------------------------------------------
                    ----------------------------------------------------------------------
                    ----------------------------------------------------------------------
                    
                    
                    
                    -----------------------------------------------------------------
                    -------------------------NEW TAB---------------------------------
                    -----------------------------------------------------------------

                    -- Which layers each articulation lets through.
                    --
                    -- Layers are a chain: layer 1 is always there, and every layer after it
                    -- can be switched off by an articulation in a layer before it, never by
                    -- one after. So a row only needs a column for the layers that follow it,
                    -- and the lower left of the table is empty on purpose.
                    --
                    -- Everything starts on, which is what every script already does, so a map
                    -- that never comes here behaves exactly as before.
                    openDynamicLayersTab = key_commands.pressed("tab.dynamicLayers")
                    settingsTabFlag = openDynamicLayersTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Dynamic Layers', openDynamicLayersTab, settingsTabFlag) then
                        setToolTipFunc(key_commands.useText("tab.dynamicLayers", "select tab"))
                        scriptShared = false

                        -- Opening the tab goes through the arrangement first and puts right
                        -- whatever cannot be true: a set of layers with more than one of its
                        -- faces ticked in a row, and a box about a layer the row has no say
                        -- over. Neither is read by the surfaces, so nothing about the script
                        -- changes -- but a tick nothing acts on reads exactly like a tick that
                        -- works, and this is the moment before somebody reads them.
                        --
                        -- On opening and not every frame: it walks every row against every
                        -- layer, and the table cannot be put back into either state while it
                        -- is open -- every way of ticking a box goes through oneTickPerSet.
                        if not dynamicLayersTabWasOpen then
                            dynamicLayersTabWasOpen = true
                            local openLayers = dynamic_layers.layersFrom(tableInfo)
                            -- A map that has never said is given what the last one was set to:
                            -- somebody working in one-dimensional libraries works in them for
                            -- the next script as well. Said once, here, so that from now on the
                            -- script's own answer is the only one anything reads.
                            -- Written only where it is on: off is what a map that says
                            -- nothing already means, so writing it would put a line in every
                            -- map ever made to say what it was already saying.
                            if (layerInfo == nil or layerInfo.oneDimensional == nil)
                                and appSettings.dynamicLayersOneDimensional == true
                                and #openLayers > 1 then
                                layerInfo = layerInfo or {}
                                layerInfo.oneDimensional = true
                            end
                            local fixed
                            layerInfo, fixed = dynamic_layers.tidy(layerInfo, openLayers,
                                                                   layerNameOf)
                            dynamicLayersTidied = fixed

                            -- A toggle layer called what its one articulation is called is
                            -- folded away. The row under it says the same word as the
                            -- heading over it, and a column of those is a table twice as
                            -- tall as it needs to be -- so "Add Tremolo" holding "Add
                            -- Tremolo" comes up folded, while one holding "On" does not:
                            -- there the row is telling you something the name does not.
                            --
                            -- Only where nothing has been said about this layer yet, so
                            -- opening one by hand and coming back to the tab does not fold
                            -- it again behind you.
                            if not dynamicLayersCollapsed then dynamicLayersCollapsed = {} end
                            for _, layer in ipairs(openLayers) do
                                if dynamicLayersCollapsed[layer.number] == nil
                                    and #layer.articulations == 1
                                    and dynamic_layers.shownName(layerNameOf(layer.number))
                                        == tostring(layer.articulations[1].title or "") then
                                    dynamicLayersCollapsed[layer.number] = true
                                end
                            end
                        end

                        -- The boxes are drawn rather than taken from ImGui_Checkbox.
                        --
                        -- A checkbox only reports a click once the button is let go, so a
                        -- value could never be dragged across its neighbours: by the time
                        -- the first box answered, the drag was already over. This reserves
                        -- the space, draws the box, and says whether the mouse is over it,
                        -- leaving the clicking to the caller -- which acts on mouse down.
                        local function dynamicLayerBox(id, ticked, grey, border, partial, faded)
                            local size = 16
                            local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                            reaper.ImGui_InvisibleButton(ctx, id, size, size)
                            -- AllowWhenBlockedByActiveItem, or the drag cannot work at all:
                            -- once the first box is pressed ImGui holds it active, and every
                            -- other item reads as not hovered until the button is let go --
                            -- which is exactly the span a drag happens in.
                            local hovered = reaper.ImGui_IsItemHovered(ctx,
                                reaper.ImGui_HoveredFlags_AllowWhenBlockedByActiveItem())
                            local frame = hovered and colorDarkGrey or colorBlack
                            reaper.ImGui_DrawList_AddRectFilled(draw_list, x, y, x + size, y + size, frame, 3)
                            -- The border is the layer's own colour, so the rows belonging to
                            -- one layer read as a block. The layer's own box is drawn dimmer
                            -- throughout, so it reads as a summary of the column rather than
                            -- another thing to set.
                            reaper.ImGui_DrawList_AddRect(draw_list, x, y, x + size, y + size,
                                border or (grey and colorDarkGrey or colorLightGrey), 3)
                            if not ticked and faded then
                                -- Off for this articulation, but another in the same layer
                                -- still shows the column, so the layer is not done away
                                -- with -- just not available here.
                                reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                    x + 4, y + 4, x + size - 4, y + size - 4, colorDarkGrey, 2)
                            end
                            if ticked then
                                local mark = grey and colorGrey or colorWhite
                                if partial then
                                    -- Half the square, cut corner to corner: some of the
                                    -- articulations in this layer show the column and some
                                    -- of them do not.
                                    reaper.ImGui_DrawList_AddTriangleFilled(draw_list,
                                        x + 4, y + 4, x + size - 4, y + 4, x + 4, y + size - 4, mark)
                                else
                                    reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                        x + 4, y + 4, x + size - 4, y + size - 4, mark, 2)
                                end
                            end
                            return hovered
                        end

                        -- The layer's colour, next to its name, and a picker behind it.
                        local function dynamicLayerColorButton(id, layerNumber)
                            local size = 14
                            local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                            reaper.ImGui_InvisibleButton(ctx, id, size + 4, size)
                            local hovered = reaper.ImGui_IsItemHovered(ctx)
                            local color = layerColorFor(layerNumber)
                            reaper.ImGui_DrawList_AddRectFilled(draw_list, x, y + 1, x + size, y + size + 1,
                                color, 4)
                            if hovered then
                                reaper.ImGui_DrawList_AddRect(draw_list, x, y + 1, x + size, y + size + 1,
                                    colorWhite, 4)
                                setToolTipFunc("Colour of this layer")
                            end
                            if hovered and mouseRelease then
                                reaper.ImGui_OpenPopup(ctx, "layerSettings" .. id)
                            end
                            layerSettingsPopup(id, layerNumber)
                            return color
                        end

                        -- What a box says when the mouse is over it: the layer it lets
                        -- through, by its colour and its name, and then what is in it.
                        local function dynamicLayerTip(layerNumber, name, colour, articulations, note)
                            if reaper.ImGui_BeginTooltip(ctx) then
                                local size = 12
                                local x, y = reaper.ImGui_GetCursorScreenPos(ctx)
                                reaper.ImGui_Dummy(ctx, size, size)
                                reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                    x, y + 2, x + size, y + size + 2, colour, 3)
                                reaper.ImGui_SameLine(ctx)
                                reaper.ImGui_TextColored(ctx, colorGrey, name)
                                for _, title in ipairs(articulations) do
                                    reaper.ImGui_Text(ctx, title)
                                end
                                -- Why the box cannot be ticked where it cannot. The layer and
                                -- what it holds come first either way: the question the tip
                                -- answers is which layer this column is.
                                if note then
                                    reaper.ImGui_Separator(ctx)
                                    reaper.ImGui_TextColored(ctx, colorGrey, note)
                                end
                                reaper.ImGui_EndTooltip(ctx)
                            end
                        end

                        -- The box at the right of the first column, for a whole row at once.
                        --
                        -- Put at a fixed place in the cell rather than after the name, so the
                        -- boxes of every row line up down the edge of the column. The column
                        -- is made wide enough for the longest name and this besides.
                        local function dynamicLayerRowBox(id, any, all, at)
                            reaper.ImGui_SameLine(ctx, at)
                            return dynamicLayerBox(id, any, true, nil, any and not all)
                        end

                        -- Which row the mouse was over. Column 0 is drawn before the boxes
                        -- of its own row, so the name cannot know yet whether one of them is
                        -- about to be hovered: it goes by what was hovered last frame, which
                        -- at frame rate is not something you can see.
                        local hoveredRowWas = dynamicLayersHoveredRow
                        dynamicLayersHoveredRow = nil

                        -- A bar behind a row's name, for the row the mouse is in. Drawn
                        -- before the text so the text lands on top of it.
                        local function dynamicLayerRowName(label, key, draw)
                            local lit = (hoveredRowWas == key)
                            if lit then
                                -- across the rest of the column, not just the text, so the
                                -- row reads as one thing all the way to its box
                                local tx, ty = reaper.ImGui_GetCursorScreenPos(ctx)
                                local across = reaper.ImGui_GetContentRegionAvail(ctx) or 0
                                local _, th = reaper.ImGui_CalcTextSize(ctx, label, 0, 0)
                                reaper.ImGui_DrawList_AddRectFilled(draw_list,
                                    tx - 4, ty - 2, tx + across, ty + th + 2, colorRowHighlight, 3)
                            end
                            draw(label, lit)
                        end

                        if not dynamicLayersCollapsed then dynamicLayersCollapsed = {} end

                        -- A tick can be dragged across the boxes that follow it. The value
                        -- being applied is the one the first box was set to, and it lasts
                        -- until the button is let go, wherever that happens.
                        if dynamicLayersPainting and not reaper.ImGui_IsMouseDown(ctx, 0) then
                            dynamicLayersPainting = false
                        end

                        local layers = dynamic_layers.layersFrom(tableInfo)
                        if #layers < 2 then
                            reaper.ImGui_TextColored(ctx, colorGrey,
                                "Add a Layer column and give articulations more than one layer to use this.")
                        else
                            reaper.ImGui_TextColored(ctx, colorGrey,
                                "Tick a layer to let an articulation show it. Everything starts ticked.")

                            -- The map's, not the Creator's. It changes what the map MEANS --
                            -- which layers a given articulation shows -- so the surfaces have
                            -- to read it, and they read the map. It is kept in appSettings
                            -- besides, as what a map that has never said gets when the tab is
                            -- opened: somebody who works in one-dimensional libraries works in
                            -- them for the next map too.
                            local oneDimensional = dynamic_layers.oneDimensional(layerInfo)
                            if reaper.ImGui_Checkbox(ctx, "One dimensioned layers", oneDimensional) then
                                layerInfo = layerInfo or {}
                                layerInfo.oneDimensional = not oneDimensional
                                appSettings.dynamicLayersOneDimensional = not oneDimensional
                                saveAppSettings()
                            end
                            setToolTipFunc("A layer settles only the step after it, the way most of the\n" ..
                                "Synchron libraries are built. Off, it speaks about everything that follows it.\n\n" ..
                                "On, an untick in the step that settles a layer is the whole answer: no layer\n" ..
                                "further up can let it back through, because none of them speaks about it.\n" ..
                                "This is kept with the script, so the surfaces read the layers the way this\n" ..
                                "table shows them.")

                            reaper.ImGui_SameLine(ctx)
                            if reaper.ImGui_Checkbox(ctx, "Hide last layer from table",
                                    appSettings.dynamicLayersHideLastLayer) then
                                appSettings.dynamicLayersHideLastLayer =
                                    not appSettings.dynamicLayersHideLastLayer
                                saveAppSettings()
                            end
                            setToolTipFunc("The last step has nothing after it to speak about, so its rows\n" ..
                                "hold no boxes at all.")

                            reaper.ImGui_NewLine(ctx)

                            -- One column per layer that can be spoken about, which is every
                            -- layer but the first: nothing can hide layer 1.
                            local columns = {}
                            for i = 2, #layers do columns[#columns + 1] = layers[i] end

                            local flags = reaper.ImGui_TableFlags_RowBg() |
                                          reaper.ImGui_TableFlags_Borders() |
                                          reaper.ImGui_TableFlags_ScrollX() |
                                          reaper.ImGui_TableFlags_ScrollY() |
                                          reaper.ImGui_TableFlags_NoHostExtendX()
                            -- Stop short of the row of buttons at the bottom of the window,
                            -- the way the mappings table does, so they are never pushed off.
                            local dynamicLayersHeight = math.max(60,
                                (windowH or 0) - reaper.ImGui_GetCursorPosY(ctx) - (bottomRowSpace() + 10))
                            -- Every column is as wide as the longest thing in it, so a name
                            -- is never cut off and a short one takes no more room than it
                            -- needs. A collapsed layer's articulations are not on screen, so
                            -- they are not measured either.
                            local function textW(text)
                                return (reaper.ImGui_CalcTextSize(ctx, text, 0, 0))
                            end
                            local cellPad = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                            local pad = math.ceil((cellPad or 4) * 2) + 4
                            local nameOf = layerNameOf

                            -- Which layers a given layer is allowed to speak about at all.
                            --
                            -- Asked of the module rather than worked out here, because the
                            -- surfaces ask it of the module too: a box this table draws and a
                            -- box the surfaces read have to be the same box, or the table
                            -- would show a tick nothing acts on.
                            --
                            -- Two rules always: only the layers after it, and never another
                            -- face of its own set. One-dimensional adds a third -- no further
                            -- than the end of the step that follows its own.
                            local says = dynamic_layers.says(layers, nameOf, oneDimensional)
                            local function targetsFor(layerNumber)
                                return says[layerNumber] or {}
                            end

                            local articulationCountOf = {}
                            for _, entry in ipairs(layers) do
                                articulationCountOf[entry.number] = #entry.articulations
                            end

                            -- Whether the column can still be got at from this articulation
                            -- along some path of ticks, which makes an untick here count for
                            -- nothing: a tick wins over an untick.
                            --
                            -- The whole way down, not one layer at a time. Vel. range lets the
                            -- Articulation layer through, whose Long notes lets Type:2 through,
                            -- whose Cantabile lets Vibrato:1 through, whose XF vibrato lets XF
                            -- vibrato:2 through -- so Vel. range unticking XF vibrato:2 settles
                            -- nothing at all, four layers up the chain, and its boxes in that
                            -- column are shaded to say so.
                            --
                            -- The first step is this articulation's own ticks. After that it is
                            -- any articulation of the layer reached, since which one will be
                            -- picked is not a thing the table knows.
                            local function overriddenBetween(fromLayer, articulation, target)
                                local reached, queue = {}, {}
                                local fromHere = targetsFor(fromLayer)
                                for _, candidate in ipairs(layers) do
                                    local step = candidate.number
                                    if step ~= target and fromHere[step]
                                        and not dynamic_layers.hides(layerInfo, fromLayer,
                                            articulation, step) then
                                        reached[step] = true
                                        queue[#queue + 1] = step
                                    end
                                end

                                local at = 1
                                while at <= #queue do
                                    local step = queue[at]
                                    at = at + 1
                                    local onward = targetsFor(step)
                                    for _, candidate in ipairs(layers) do
                                        local next_ = candidate.number
                                        if onward[next_] and not reached[next_]
                                            and dynamic_layers.anyShows(layerInfo, step,
                                                articulationCountOf[step] or 0, next_) then
                                            if next_ == target then return true end
                                            reached[next_] = true
                                            queue[#queue + 1] = next_
                                        end
                                    end
                                end
                                return false
                            end

                            -- What each layer holds, for the tooltips. A box says whether a
                            -- layer gets through; this says what that layer is, which is the
                            -- one thing the table never shows -- the column heading gives the
                            -- name and a folded layer gives nothing at all.
                            local articulationsIn = {}
                            for _, layer in ipairs(layers) do
                                local names = {}
                                for _, art in ipairs(layer.articulations) do
                                    if #names == 15 then
                                        names[#names + 1] = "and " ..
                                            (#layer.articulations - 15) .. " more"
                                        break
                                    end
                                    names[#names + 1] = art.title ~= "" and art.title
                                        or ("(row " .. art.row .. ")")
                                end
                                articulationsIn[layer.number] = names
                            end

                            -- A whole column at once: every layer with a say over this one
                            -- shows it, or none of them does.
                            --
                            -- The grey box at the top of each column already does this for one
                            -- layer, and a map of any size is a column of them to click. This
                            -- is the same act repeated, asked of the heading, which is the only
                            -- place that holds the column as a whole.
                            --
                            -- Only the layers that HAVE a say are touched. An empty cell is not
                            -- an unticked one: that layer cannot reach this column at all, and
                            -- writing a tick there would be a setting nothing ever reads.
                            local function setDynamicLayerColumn(target, show)
                                -- One face of a joined set at a time, which is what a click on
                                -- a single box is careful about too -- two faces of one thing
                                -- on screen at once is not something a surface can do.
                                local joined = dynamic_layers.connected(columns, target, nameOf)
                                for _, layer in ipairs(layers) do
                                    local count = #layer.articulations
                                    if count > 0 and targetsFor(layer.number)[target] == true then
                                        layerInfo = dynamic_layers.setLayerExclusive(layerInfo,
                                            layer.number, count, target, not show, joined)
                                    end
                                end
                            end

                            -- What a column heading offers. One popup per column, named for the
                            -- layer rather than for where it sits, so folding a layer away does
                            -- not hand a heading the menu belonging to another.
                            local function dynamicLayerColumnMenu(target)
                                if not reaper.ImGui_BeginPopup(ctx, "dlColumnMenu" .. target) then
                                    return
                                end
                                if reaper.ImGui_Selectable(ctx, "Select all") then
                                    setDynamicLayerColumn(target, true)
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                setToolTipFunc("Every layer that has a say over "
                                    .. dynamic_layers.shownName(nameOf(target)) .. " shows it.")
                                if reaper.ImGui_Selectable(ctx, "Unselect all") then
                                    setDynamicLayerColumn(target, false)
                                    reaper.ImGui_CloseCurrentPopup(ctx)
                                end
                                setToolTipFunc("None of them does, which leaves "
                                    .. dynamic_layers.shownName(nameOf(target))
                                    .. "\nshowing only where a layer above it lets it through.")
                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                reaper.ImGui_EndPopup(ctx)
                            end

                            local namesWidth = textW("Layers")
                            for _, layer in ipairs(layers) do
                                -- the colour button and the name
                                namesWidth = math.max(namesWidth, 22 + textW(nameOf(layer.number)))
                                if not dynamicLayersCollapsed[layer.number] then
                                    for _, art in ipairs(layer.articulations) do
                                        local title = art.title ~= "" and art.title or ("(row " .. art.row .. ")")
                                        namesWidth = math.max(namesWidth, textW("    " .. title))
                                    end
                                end
                            end

                            -- The row boxes line up down the edge of the column, so the column
                            -- holds the longest name and that besides. Both come off the one
                            -- number, or the boxes would sit over the names or past the edge.
                            local rowBoxAt = namesWidth + 14
                            local firstWidth = rowBoxAt + 16

                            if reaper.ImGui_BeginTable(ctx, 'dynamicLayersTable', #columns + 1, flags,
                                    0, dynamicLayersHeight) then
                                reaper.ImGui_TableSetupScrollFreeze(ctx, 1, 1)
                                reaper.ImGui_TableSetupColumn(ctx, "Layers",
                                    reaper.ImGui_TableColumnFlags_WidthFixed(), firstWidth + pad)
                                for _, layer in ipairs(columns) do
                                    local heading = nameOf(layer.number)
                                    -- Never narrower than the box it has to hold.
                                    reaper.ImGui_TableSetupColumn(ctx, heading,
                                        reaper.ImGui_TableColumnFlags_WidthFixed(),
                                        math.max(textW(heading), 16) + pad)
                                end
                                -- Drawn a column at a time rather than with TableHeadersRow,
                                -- so the first header can be clicked: it folds every layer
                                -- away, or opens every one of them if any is folded.
                                reaper.ImGui_TableNextRow(ctx, reaper.ImGui_TableRowFlags_Headers())
                                for column = 0, #columns do
                                    reaper.ImGui_TableSetColumnIndex(ctx, column)
                                    -- Parenthesised: the name comes back with more beside it,
                                    -- and Lua would hand every one of them to TableHeader.
                                    reaper.ImGui_TableHeader(ctx,
                                        (reaper.ImGui_TableGetColumnName(ctx, column)))
                                    if column == 0 then
                                        if reaper.ImGui_IsItemHovered(ctx) then
                                            local anyFolded = false
                                            for _, layer in ipairs(layers) do
                                                if dynamicLayersCollapsed[layer.number] then anyFolded = true end
                                            end
                                            setToolTipFunc(anyFolded
                                                and "Click to open every layer"
                                                or "Click to fold every layer away")
                                            if mouseRelease then
                                                for _, layer in ipairs(layers) do
                                                    dynamicLayersCollapsed[layer.number] = not anyFolded
                                                end
                                            end
                                        end
                                    else
                                        -- Every other heading is a layer, and holds its column.
                                        -- The first is the names, and holds nothing to tick.
                                        local target = columns[column].number
                                        if reaper.ImGui_IsItemHovered(ctx) then
                                            -- Hover and release, as the first heading does it:
                                            -- TableHeader is not a button and has its own say
                                            -- over a click.
                                            if mouseRelease then
                                                reaper.ImGui_OpenPopup(ctx, "dlColumnMenu" .. target)
                                            end
                                            dynamicLayerTip(target, nameOf(target),
                                                layerColorFor(target), articulationsIn[target],
                                                "Click to show or hide this layer everywhere.")
                                        end
                                        dynamicLayerColumnMenu(target)
                                    end
                                end

                                for _, layer in ipairs(layers) do
                                    local info = layerInfo and (layerInfo[layer.number] or layerInfo[tostring(layer.number)])
                                    local layerName = (info and info.name) or ("Layer " .. layer.number)
                                    local articulationCount = #layer.articulations

                                    local collapsed = dynamicLayersCollapsed[layer.number]
                                    local allowed = targetsFor(layer.number)
                                    local allowedList = {}
                                    for _, target in ipairs(columns) do
                                        if allowed[target.number] then
                                            allowedList[#allowedList + 1] = target.number
                                        end
                                    end

                                  -- A layer that reaches nothing has a row of empty cells: the
                                  -- last step, and with one-dimensional layers on, any step
                                  -- whose own next step has run out. That is what "the last
                                  -- layer" amounts to, so that is what is left out.
                                  if not (appSettings.dynamicLayersHideLastLayer
                                      and #allowedList == 0) then

                                    reaper.ImGui_TableNextRow(ctx)
                                    reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                    local layerColor = dynamicLayerColorButton(
                                        "_" .. layer.number, layer.number)
                                    reaper.ImGui_SameLine(ctx)
                                    -- Clicking the name folds the layer's articulations away.
                                    -- A layer with a lot of them is mostly in the way once it
                                    -- has been set up.
                                    dynamicLayerRowName(layerName, "layer:" .. layer.number,
                                        function(text, lit)
                                            reaper.ImGui_TextColored(ctx,
                                                lit and colorWhite or colorGrey, text)
                                        end)
                                    if reaper.ImGui_IsItemHovered(ctx) then
                                        setToolTipFunc(collapsed
                                            and "Click to show this layer's articulations"
                                            or "Click to fold this layer's articulations away")
                                        if mouseRelease then
                                            dynamicLayersCollapsed[layer.number] = not collapsed
                                        end
                                    end

                                    if #allowedList > 0 and articulationCount > 0 then
                                        local rowAny, rowAll = dynamic_layers.layerRowState(
                                            layerInfo, layer.number, articulationCount, allowedList)
                                        local hoveredRow = dynamicLayerRowBox(
                                            "##dlrow_" .. layer.number, rowAny, rowAll, rowBoxAt)
                                        if hoveredRow then
                                            dynamicLayersHoveredRow = "layer:" .. layer.number
                                        end
                                        if hoveredRow and mouseDown then
                                            layerInfo = dynamic_layers.setLayerRow(layerInfo,
                                                layer.number, articulationCount, allowedList, rowAny,
                                                nameOf)
                                        end
                                        if hoveredRow then
                                            setToolTipFunc(rowAny
                                                and "Click to hide every layer this one can reach"
                                                or "Click to show every layer this one can reach")
                                        end
                                    end

                                    -- The layer's own box, for the whole column at once. It
                                    -- is on while any one articulation shows the layer, and
                                    -- half filled while only some of them do, so the three
                                    -- answers -- all, some, none -- are told apart at a
                                    -- glance. Drawn grey to keep it apart from the
                                    -- articulation boxes under it.
                                    for column, target in ipairs(columns) do
                                        reaper.ImGui_TableSetColumnIndex(ctx, column)
                                        local speaksAbout = allowed[target.number] == true
                                        if speaksAbout and articulationCount > 0 then
                                            local anyShows = dynamic_layers.anyShows(
                                                layerInfo, layer.number, articulationCount, target.number)
                                            local allShow = dynamic_layers.allShow(
                                                layerInfo, layer.number, articulationCount, target.number)
                                            local hoveredAll = dynamicLayerBox(
                                                string.format("##dlall_%d_%d", layer.number, target.number),
                                                anyShows, true, layerColor, anyShows and not allShow)
                                            local joined = dynamic_layers.connected(
                                                columns, target.number, nameOf)
                                            if hoveredAll and mouseDown then
                                                layerInfo = dynamic_layers.setLayerExclusive(layerInfo,
                                                    layer.number, articulationCount, target.number, anyShows,
                                                    joined)
                                                -- and that value follows the mouse from here,
                                                -- the same as it does from an articulation box
                                                dynamicLayersPainting = true
                                                dynamicLayersPaintTo = anyShows
                                            elseif dynamicLayersPainting and hoveredAll then
                                                -- Already there if every articulation agrees
                                                -- with what is being painted; checked so a drag
                                                -- over an untouched layer writes nothing.
                                                local already
                                                if dynamicLayersPaintTo then
                                                    already = not anyShows
                                                else
                                                    already = allShow
                                                end
                                                if not already then
                                                    layerInfo = dynamic_layers.setLayerExclusive(layerInfo,
                                                        layer.number, articulationCount, target.number,
                                                        dynamicLayersPaintTo, joined)
                                                end
                                            end
                                            if hoveredAll then
                                                dynamicLayersHoveredRow = "layer:" .. layer.number
                                                dynamicLayerTip(target.number, nameOf(target.number),
                                                    layerColorFor(target.number),
                                                    articulationsIn[target.number])
                                            end
                                        end
                                    end

                                    for articulation, art in ipairs(collapsed and {} or layer.articulations) do
                                        reaper.ImGui_TableNextRow(ctx)
                                        reaper.ImGui_TableSetColumnIndex(ctx, 0)
                                        dynamicLayerRowName(
                                            "    " .. (art.title ~= "" and art.title
                                                or ("(row " .. art.row .. ")")),
                                            layer.number .. ":" .. articulation,
                                            function(text, lit)
                                                if lit then
                                                    reaper.ImGui_TextColored(ctx, colorWhite, text)
                                                else
                                                    reaper.ImGui_Text(ctx, text)
                                                end
                                            end)

                                        if #allowedList > 0 then
                                            local rowAny, rowAll = dynamic_layers.rowState(
                                                layerInfo, layer.number, articulation, allowedList)
                                            local hoveredRow = dynamicLayerRowBox(
                                                string.format("##dlrow_%d_%d", layer.number, articulation),
                                                rowAny, rowAll, rowBoxAt)
                                            if hoveredRow then
                                                dynamicLayersHoveredRow = layer.number .. ":" .. articulation
                                            end
                                            if hoveredRow and mouseDown then
                                                -- nameOf, so showing every layer the row can
                                                -- reach still shows one face of a set and not
                                                -- all of them: two faces on show at once is not
                                                -- a thing a surface can do.
                                                layerInfo = dynamic_layers.setRow(layerInfo,
                                                    layer.number, articulation, allowedList, rowAny,
                                                    nameOf)
                                            end
                                            if hoveredRow then
                                                setToolTipFunc(rowAny
                                                    and "Click to hide every layer this articulation can reach"
                                                    or "Click to show every layer this articulation can reach")
                                            end
                                        end

                                        -- Which face of each set this row already lets
                                        -- through. Only one of a set is ever on show, so the
                                        -- rest of that set has nothing to offer here: those
                                        -- boxes are drawn as unavailable. Clicking one still
                                        -- moves the tick to it, which is the only way there is
                                        -- to change which face a row shows.
                                        --
                                        -- Worked out before the columns are drawn, because the
                                        -- answer for the first column of a set depends on the
                                        -- last.
                                        local setShowing = {}
                                        for _, target in ipairs(columns) do
                                            if allowed[target.number] then
                                                local set = dynamic_layers.baseName(nameOf(target.number))
                                                if set and setShowing[set] == nil
                                                    and not dynamic_layers.hides(layerInfo,
                                                        layer.number, articulation, target.number) then
                                                    setShowing[set] = target.number
                                                end
                                            end
                                        end

                                        for column, target in ipairs(columns) do
                                            reaper.ImGui_TableSetColumnIndex(ctx, column)
                                            if allowed[target.number] then
                                                local hidden = dynamic_layers.hides(
                                                    layerInfo, layer.number, articulation, target.number)
                                                -- Unticked here, but a layer in between still
                                                -- lets the column through, so the untick does
                                                -- nothing.
                                                local elsewhere = hidden and overriddenBetween(
                                                    layer.number, articulation, target.number)
                                                local set = dynamic_layers.baseName(nameOf(target.number))
                                                local sibling = set and setShowing[set]
                                                    and setShowing[set] ~= target.number
                                                    and setShowing[set] or nil
                                                local hovered = dynamicLayerBox(
                                                    string.format("##dl_%d_%d_%d",
                                                        layer.number, articulation, target.number),
                                                    not hidden, false, layerColor, false,
                                                    elsewhere or sibling ~= nil)
                                                if hovered then
                                                    dynamicLayersHoveredRow = layer.number .. ":" .. articulation
                                                end

                                                if hovered then
                                                    local note
                                                    if sibling then
                                                        note = "One of " .. set .. " at a time, and this row shows "
                                                            .. dynamic_layers.shownName(nameOf(sibling))
                                                            .. ".\nClick to show this one instead."
                                                    elseif elsewhere then
                                                        note = "Unticked here, but a layer in between still lets it\nthrough, so this changes nothing."
                                                    end
                                                    dynamicLayerTip(target.number, nameOf(target.number),
                                                        layerColorFor(target.number),
                                                        articulationsIn[target.number], note)
                                                end

                                                if hovered and mouseDown then
                                                    if cmd and shift then
                                                        -- the only layer this articulation shows
                                                        layerInfo = dynamic_layers.only(layerInfo,
                                                            layer.number, articulation,
                                                            dynamic_layers.laterThan(layers, layer.number),
                                                            target.number)
                                                    elseif cmd then
                                                        -- the only articulation in this layer that
                                                        -- shows this column
                                                        layerInfo = dynamic_layers.onlyArticulation(layerInfo,
                                                            layer.number, articulationCount, articulation, target.number)
                                                    else
                                                        layerInfo = dynamic_layers.setHidesExclusive(layerInfo,
                                                            layer.number, articulation, target.number, not hidden,
                                                            dynamic_layers.connected(columns, target.number, nameOf))
                                                        -- and that value follows the mouse from here
                                                        dynamicLayersPainting = true
                                                        dynamicLayersPaintTo = not hidden
                                                    end
                                                elseif dynamicLayersPainting and hovered
                                                        and hidden ~= dynamicLayersPaintTo then
                                                    -- dragged across: take the value the drag began with
                                                    layerInfo = dynamic_layers.setHidesExclusive(layerInfo,
                                                        layer.number, articulation, target.number,
                                                        dynamicLayersPaintTo,
                                                        dynamic_layers.connected(columns, target.number, nameOf))
                                                end
                                            end
                                        end
                                    end
                                  end
                                end

                                -- Running into the edge of the table while dragging scrolls
                                -- it, so a drag can reach past what is on screen. The speed is
                                -- the square of how far into the margin the mouse has come, so
                                -- it starts gently -- near enough to the edge to be deliberate
                                -- and still slow -- and only runs away at the very edge.
                                if dynamicLayersPainting then
                                    local wx, wy = reaper.ImGui_GetWindowPos(ctx)
                                    local ww, wh = reaper.ImGui_GetWindowSize(ctx)
                                    local mx, my = reaper.ImGui_GetMousePos(ctx)
                                    local margin, fastest = 48, 24
                                    local function push(distance)
                                        if distance >= margin then return 0 end
                                        local into = (margin - math.max(distance, 0)) / margin
                                        return fastest * into * into
                                    end
                                    local dx = push(mx - wx) - push((wx + ww) - mx)
                                    local dy = push(my - wy) - push((wy + wh) - my)
                                    if dx ~= 0 then
                                        reaper.ImGui_SetScrollX(ctx, reaper.ImGui_GetScrollX(ctx) - dx)
                                    end
                                    if dy ~= 0 then
                                        reaper.ImGui_SetScrollY(ctx, reaper.ImGui_GetScrollY(ctx) - dy)
                                    end
                                end

                                reaper.ImGui_EndTable(ctx)
                            end

                        end

                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc(key_commands.useText("tab.dynamicLayers", "select tab"))
                        -- Closed, so the next opening goes through the arrangement again.
                        -- Which it has to: the rows and the layers' names can both change on
                        -- another tab, and either of them can leave a tick nothing reads.
                        dynamicLayersTabWasOpen = false
                    end
                    
                    
                    
                    ----------------------------------------------------------------------
                    -------------------------NEW TAB--------------------------------------
                    ----------------------------------------------------------------------
                    
                    if devMode then 
                        openNotationTab = key_commands.pressed("tab.notation")
                        settingsTabFlag = openNotationTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                        if reaper.ImGui_BeginTabItem(ctx, 'Notation',openNotationTab, settingsTabFlag) then
                            setToolTipFunc(key_commands.useText("tab.notation", "select tab"))
                            scriptShared = false

                            -- Two halves of one subject, and two quite different tables. A playing technique is a
                            -- marking on a note and names layers; a dynamic is a level the whole instrument is at
                            -- and is said in MIDI by a number. Keeping them in one tab and apart in it is what the
                            -- subject actually looks like.
                            if reaper.ImGui_BeginTabBar(ctx, "notationTabs") then
                                if reaper.ImGui_BeginTabItem(ctx, "Playing techniques") then
                                    reaper.ImGui_TextColored(ctx, 0x777777FF,
                                        'Notation is in development. What is set here IS written into the script -- save it and try it on a track.')
                                    if reaper.ImGui_IsItemHovered(ctx) then
                                        setToolTipFunc(
                                            "A score marking on a note, or a text on the staff, moves the layers this grid names.\n\n"
                                            .. "What arrives is REAPER's own word for a marking, and for a good many of them REAPER writes nothing at all -- those cells read perfectly well to a person and no script can match them. The line below says which.\n\n"
                                            .. "The words themselves have not been checked against every marking REAPER can write. If one does not fire, that is the likeliest reason.")
                                    end

                                    -- Score markings down the side, layers across the top. A cell says
                                    -- which articulation a layer goes to when the marking is on the
                                    -- note, and a marking that says nothing about a layer leaves it
                                    -- alone -- so "marcato in a slurred phrase" is two rows naming two
                                    -- different layers and neither has to know about the other.
                                    --
                                    -- Everything about what a marking IS -- how long it lasts, what it
                                    -- is about, what it can share a note with -- is in musicxml, and
                                    -- everything about the cells is in notation_grid. This draws them.
                                    if notation_grid then
                                        local layers = dynamic_layers.layersFrom(tableInfo)
                                        local notation = (layerInfo and layerInfo.notation) or {}

                                        -- No undo point on any of this. The Creator's undo carries
                                        -- {tableInfo, mapping} and nothing else, so layerInfo -- which
                                        -- is where the arrangement lives as well as the grid -- has
                                        -- never been undoable. Committing a snapshot here would push an
                                        -- entry that restores neither, and cmd+Z would then quietly
                                        -- undo whatever row edit came before instead.
                                        local function keepNotation(changed)
                                            if not changed then return end
                                            layerInfo = layerInfo or {}
                                            -- Nothing in the grid is stored as nothing at all, so a map
                                            -- that has been in and out of this tab is no bigger for it.
                                            layerInfo.notation = next(notation) ~= nil and notation or nil
                                        end

                                        if #layers == 0 then
                                            reaper.ImGui_TextColored(ctx, colorGrey,
                                                "Add some articulations first -- there are no layers to point a marking at.")
                                        else
                                            local rows = notation_grid.rows()
                                            local attached = notation_grid.attachedCount(notation)
                                            local linked, unlinked = notation_grid.linkable(notation)

                                            reaper.ImGui_TextColored(ctx, colorGrey,
                                                (notation_grid.hasDefault(notation) and "Default set, " or "No default, ")
                                                .. (attached == 0 and "nothing attached."
                                                    or (attached .. (attached == 1 and " marking attached." or " markings attached."))))
                                            if reaper.ImGui_IsItemHovered(ctx) then
                                                -- A marking REAPER has no word for can be filled in
                                                -- and reads perfectly well to a person, and the
                                                -- generated script will never match it, because
                                                -- there is nothing coming in to match. Said here
                                                -- rather than left to be discovered.
                                                setToolTipFunc(#unlinked == 0
                                                    and ((#linked == 0 and "Nothing attached yet."
                                                        or (#linked .. (#linked == 1 and " marking is" or " markings are")
                                                            .. " readable from a score, and the generated script matches "
                                                            .. (#linked == 1 and "it." or "them."))))
                                                    or ("REAPER has no notation text for "
                                                        .. table.concat(unlinked, ", ")
                                                        .. ".\nThose cells mean something to a person reading this grid, but no script can match them -- nothing comes in to match.\n"
                                                        .. (#linked > 0 and ("The other " .. #linked .. " can be read from a score.") or "")))
                                            end

                                            -- The buttons on a line of their own, under what the
                                            -- grid holds. The same shape as the icon column's auto fill: it works
                                            -- out what it would do, and writing it is one undo step.
                                            local proposals = notation_grid.guessFrom(tableInfo, layers, notation)
                                            if #proposals == 0 then reaper.ImGui_BeginDisabled(ctx) end
                                            if reaper.ImGui_Button(ctx, "Fill in from icons and names") then
                                                notation = notation_grid.apply(notation, proposals)
                                                keepNotation(true)
                                            end
                                            if #proposals == 0 then reaper.ImGui_EndDisabled(ctx) end
                                            if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled()) then
                                                setToolTipFunc(#proposals == 0
                                                    and "Nothing left to read: every articulation that says what it is has been attached."
                                                    or ("Attach " .. #proposals .. " articulation" .. (#proposals == 1 and "" or "s")
                                                        .. " by the icon each was given, or failing that by its name. Leaves anything already set alone."))
                                            end

                                            reaper.ImGui_SameLine(ctx)
                                            if attached == 0 then reaper.ImGui_BeginDisabled(ctx) end
                                            if reaper.ImGui_Button(ctx, "Clear all") then
                                                notation = notation_grid.clearAll()
                                                keepNotation(true)
                                            end
                                            if attached == 0 then reaper.ImGui_EndDisabled(ctx) end

                                            local function textW(text)
                                                return (reaper.ImGui_CalcTextSize(ctx, text, 0, 0))
                                            end
                                            local cellPad = reaper.ImGui_GetStyleVar(ctx, reaper.ImGui_StyleVar_CellPadding())
                                            local pad = math.ceil((cellPad or 4) * 2) + 4

                                            -- Every column holds the longest title that can land in it,
                                            -- so a cell never cuts a name off and a narrow layer takes
                                            -- no more room than it needs.
                                            local nameWidth = textW("Notation")
                                            for _, row in ipairs(rows) do
                                                nameWidth = math.max(nameWidth, textW("    " .. (row.label or row.name or "")))
                                            end
                                            local colWidth = {}
                                            for _, layer in ipairs(layers) do
                                                local widest = textW(layerNameOf(layer.number))
                                                for _, art in ipairs(layer.articulations) do
                                                    widest = math.max(widest, textW(art.title ~= "" and art.title
                                                        or ("(row " .. art.row .. ")")))
                                                end
                                                colWidth[layer.number] = math.max(widest, 40) + pad
                                            end

                                            local flags = reaper.ImGui_TableFlags_RowBg() |
                                                          reaper.ImGui_TableFlags_Borders() |
                                                          reaper.ImGui_TableFlags_ScrollX() |
                                                          reaper.ImGui_TableFlags_ScrollY() |
                                                          reaper.ImGui_TableFlags_NoHostExtendX()
                                            local height = math.max(60,
                                                (windowH or 0) - reaper.ImGui_GetCursorPosY(ctx) - (bottomRowSpace() + 10))

                                            if reaper.ImGui_BeginTable(ctx, 'notationTable', #layers + 1, flags,
                                                    0, height) then
                                                reaper.ImGui_TableSetupScrollFreeze(ctx, 1, 1)
                                                reaper.ImGui_TableSetupColumn(ctx, "Notation",
                                                    reaper.ImGui_TableColumnFlags_WidthFixed(), nameWidth + pad)
                                                for _, layer in ipairs(layers) do
                                                    reaper.ImGui_TableSetupColumn(ctx, layerNameOf(layer.number),
                                                        reaper.ImGui_TableColumnFlags_WidthFixed(),
                                                        colWidth[layer.number])
                                                end
                                                reaper.ImGui_TableHeadersRow(ctx)

                                                local changed = false
                                                for _, row in ipairs(rows) do
                                                    reaper.ImGui_TableNextRow(ctx)
                                                    reaper.ImGui_TableSetColumnIndex(ctx, 0)

                                                    if row.heading then
                                                        -- What the group is about, and how long anything
                                                        -- in it lasts. The scope is on the heading
                                                        -- rather than on every row because a group's
                                                        -- markings all share it.
                                                        reaper.ImGui_TextColored(ctx, colorGrey, row.label)
                                                        if reaper.ImGui_IsItemHovered(ctx) then
                                                            setToolTipFunc(row.scope == "note"
                                                                and "One of these at most, and only on the note it is written over."
                                                                or (row.scope == "span"
                                                                    and "Runs between two notes rather than sitting on one."
                                                                    or "A state the staff is in, from here until something cancels it."))
                                                        end
                                                    else
                                                        local shown, _ = notation_grid.columnsFor(notation, row.name,
                                                            layers, layerInfo, layerNameOf)
                                                        local isAttached = notation_grid.attached(notation, row.name)

                                                        -- The Default row is not a marking and is
                                                        -- not indented under a group heading: it
                                                        -- lines up with the headings, because it is
                                                        -- above all of them rather than in one.
                                                        local inset = row.default and 0 or 12
                                                        if inset > 0 then reaper.ImGui_Indent(ctx, inset) end
                                                        if isAttached then
                                                            reaper.ImGui_Text(ctx, row.name)
                                                        else
                                                            reaper.ImGui_TextColored(ctx, colorGrey, row.name)
                                                        end
                                                        if inset > 0 then reaper.ImGui_Unindent(ctx, inset) end
                                                        if reaper.ImGui_IsItemHovered(ctx) then
                                                            if row.default then
                                                                setToolTipFunc(
                                                                    "What each layer plays when the score says nothing -- no marking on the note, nothing on the staff.\n"
                                                                    .. "Every marking below is laid on top of this, so a row only has to name the layers it changes.\n"
                                                                    .. (isAttached and "Right-click to clear it."
                                                                        or "Nothing set. Click a cell to choose an articulation."))
                                                            elseif row.alias then
                                                                setToolTipFunc(row.name .. " is how "
                                                                    .. table.concat(row.alias, " and ")
                                                                    .. " are written together. Set those two instead unless a score names it directly.")
                                                            else
                                                                setToolTipFunc(isAttached
                                                                    and "Right-click to clear this marking."
                                                                    or "Nothing attached. Click a cell to choose an articulation.")
                                                            end
                                                        end
                                                        if reaper.ImGui_IsItemClicked(ctx, 1) and isAttached then
                                                            notation = notation_grid.clear(notation, row.name)
                                                            keepNotation(true)
                                                        end

                                                        for column, layer in ipairs(layers) do
                                                            reaper.ImGui_TableSetColumnIndex(ctx, column)
                                                            local chosen = notation_grid.chosen(notation, row.name, layer.number)
                                                            local reachable = shown[layer.number] and true or false
                                                            local id = "nt" .. row.name .. "_" .. layer.number

                                                            -- A column this row has switched off is still
                                                            -- drawn, and a cell already in it still shows
                                                            -- what it said: putting the layer above back
                                                            -- brings the whole row back, and a cell that
                                                            -- vanished would look like one that was lost.
                                                            if not reachable then reaper.ImGui_BeginDisabled(ctx) end
                                                            local label = (chosen or "-") .. "##" .. id
                                                            if reaper.ImGui_Selectable(ctx, label, chosen ~= nil) then
                                                                reaper.ImGui_OpenPopup(ctx, id)
                                                            end
                                                            if not reachable then reaper.ImGui_EndDisabled(ctx) end

                                                            if reaper.ImGui_IsItemHovered(ctx, reaper.ImGui_HoveredFlags_AllowWhenDisabled()) then
                                                                setToolTipFunc(not reachable
                                                                    and ("This layer is switched off by what " .. row.name
                                                                         .. " chose further left. Change that and it comes back.")
                                                                    or (chosen and ("Set to " .. chosen .. ". Click to change it.")
                                                                        or "Nothing set. Click to choose an articulation."))
                                                            end

                                                            if reaper.ImGui_BeginPopup(ctx, id) then
                                                                if reaper.ImGui_Selectable(ctx, "(nothing)##none" .. id, chosen == nil) then
                                                                    notation = notation_grid.setChosen(notation, row.name,
                                                                        layer.number, nil)
                                                                    keepNotation(true)
                                                                end
                                                                reaper.ImGui_Separator(ctx)
                                                                -- Each name carries what it is
                                                                -- already assigned to, so the list
                                                                -- doubles as the overview of this
                                                                -- layer: what is spoken for, what is
                                                                -- spoken for twice, and what nothing
                                                                -- has asked for yet.
                                                                --
                                                                -- Within THIS layer only. A title is
                                                                -- only one articulation within one
                                                                -- layer, so counting a namesake in
                                                                -- another layer would be counting a
                                                                -- different thing.
                                                                for _, art in ipairs(layer.articulations) do
                                                                    local title = art.title
                                                                    if title ~= "" then
                                                                        local already = notation_grid.markingsFor(
                                                                            notation, layer.number, title)
                                                                        local label = title
                                                                        if #already > 0 then
                                                                            label = label .. "   ("
                                                                                .. table.concat(already, ", ") .. ")"
                                                                        end
                                                                        if reaper.ImGui_Selectable(ctx, label .. "##" .. id .. art.row,
                                                                                chosen == title) then
                                                                            notation = notation_grid.setChosen(notation,
                                                                                row.name, layer.number, title)
                                                                            keepNotation(true)
                                                                        end
                                                                        if reaper.ImGui_IsItemHovered(ctx) then
                                                                            setToolTipFunc(#already == 0
                                                                                and (title .. " is not assigned to anything in this layer yet.")
                                                                                or (title .. " is already what "
                                                                                    .. table.concat(already, ", ")
                                                                                    .. (#already == 1 and " asks for" or " ask for")
                                                                                    .. " in this layer. Several markings pointing at one articulation is ordinary -- staccato and staccatissimo often share a sample."))
                                                                        end
                                                                    end
                                                                end
                                                                if escape then reaper.ImGui_CloseCurrentPopup(ctx) end
                                                                reaper.ImGui_EndPopup(ctx)
                                                            end
                                                        end
                                                    end
                                                end

                                                reaper.ImGui_EndTable(ctx)
                                            end
                                        end
                                    else
                                        reaper.ImGui_TextColored(ctx, colorGrey,
                                            "notation_grid.lua is missing, so the grid cannot be drawn.")
                                    end
                                    reaper.ImGui_EndTabItem(ctx)
                                end

                                if reaper.ImGui_BeginTabItem(ctx, "Dynamics") then
                                    notationDynamicsPanel()
                                    reaper.ImGui_EndTabItem(ctx)
                                end

                                reaper.ImGui_EndTabBar(ctx)
                            end

                            reaper.ImGui_EndTabItem(ctx)
                        else
                            setToolTipFunc(key_commands.useText("tab.notation", "select tab"))
                        end  
                    end
                    
                    local textInputWidth = math.ceil(appSettings.fontSize/100 * minimumsWidth)
                    local infoTextOffset = 0--130
                    function textInputsForSharingAppSettings(value, info)
                        local text = appSettings[value]
                        
                        reaper.ImGui_TextColored(ctx, colorGrey,value)
                        --reaper.ImGui_SameLine(ctx, infoTextOffset)
                        reaper.ImGui_SetNextItemWidth(ctx, textInputWidth)
                        ret, appSettings[value] = reaper.ImGui_InputText(ctx, "##"..value, text)
                        if ret then 
                            saveAppSettings()
                        end
                        if info then 
                            --reaper.ImGui_SameLine(ctx, textInputWidth + infoTextOffset + 10)
                            --reaper.ImGui_TextColored(ctx, colorGrey, info)
                            setToolTipFunc(info)
                        end
                    end
                    
                    
                    function textInputsForSharingInstrumentSettings(value, info, multiline, defaultValue, alsoAppSettings, required)
                        local hasValue = instrumentSettings[value] ~= "" and instrumentSettings[value] ~= nil
                        reaper.ImGui_TextColored(ctx, colorGrey, value)
                        if not hasValue and required then 
                            reaper.ImGui_SameLine(ctx)
                            reaper.ImGui_TextColored(ctx, colorGrey, "(required)")
                        end
                        value = value:gsub(" ", "")
                        --reaper.ImGui_SameLine(ctx, infoTextOffset)
                        local text = instrumentSettings[value]
                        reaper.ImGui_SetNextItemWidth(ctx, textInputWidth)
                        if multiline then 
                            ret, instrumentSettings[value] = reaper.ImGui_InputTextMultiline(ctx, "##"..value, text)
                        else
                            ret, instrumentSettings[value] = reaper.ImGui_InputText(ctx, "##"..value, text)
                        end
                        
                        if alsoAppSettings and ret then 
                            appSettings[value] = instrumentSettings[value]
                            saveAppSettings()
                        end
                        
                        if info then 
                            --reaper.ImGui_SameLine(ctx, textInputWidth + infoTextOffset + 10)
                            --reaper.ImGui_TextColored(ctx, colorGrey, info)
                            setToolTipFunc(info)
                        end
                        return hasValue
                    end
                    
                    ----------------------------------------------------------------------
                    -------------------------NEW TAB--------------------------------------
                    ----------------------------------------------------------------------
                    
                    openSharingTab = key_commands.pressed("tab.sharing")
                    settingsTabFlag = openSharingTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'Sharing',openSharingTab, settingsTabFlag) then
                        setToolTipFunc(key_commands.useText("tab.sharing", "select tab"))
                        local childSizeW = windowW - 16
                        if reaper.ImGui_BeginChild(ctx, "instrument settings", childSizeW, windowH - reaper.ImGui_GetCursorPosY(ctx) - (bottomRowSpace() + 8)) then 
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_SameLine(ctx, infoTextOffset)
                            reaper.ImGui_Text(ctx, 'Share your script with others!')
                            
                            reaper.ImGui_NewLine(ctx) 
                            reaper.ImGui_SameLine(ctx, infoTextOffset)
                            reaper.ImGui_TextColored(ctx, colorGrey, 'Add info to make it easier to find in the Articulations Scripts Browser')
                            
                            reaper.ImGui_NewLine(ctx) 
                            
                            if not instrumentSettings.Creator and appSettings.Creator then instrumentSettings.Creator = appSettings.Creator end
                            local creator = textInputsForSharingInstrumentSettings("Creator", "Your user name", nil, nil, true, true) -- your name
                            reaper.ImGui_Spacing(ctx)
                            local vendor = textInputsForSharingInstrumentSettings("Vendor", "Library manefactor", nil, nil, nil, true) -- g[1]
                            reaper.ImGui_Spacing(ctx)
                            local product = textInputsForSharingInstrumentSettings("Product", "Name of the library", nil, nil, nil, true) -- g[2]
                            reaper.ImGui_Spacing(ctx)
                            local hasPatchName = instrumentSettings.Patch and instrumentSettings.Patch or mapName
                            textInputsForSharingInstrumentSettings("Patch", "Name of the patch. Script name if empty", nil, hasPatchName) -- n, if not N then after Bank 
                            reaper.ImGui_Spacing(ctx)
                            local info = textInputsForSharingInstrumentSettings("Info", "Describe the patch, how to use it or other info", true) -- m
                            if instrumentSettings.ConvertedFrom then 
                                textInputsForSharingInstrumentSettings("Converted From", "Info about where the patch might come from. Remove this if the info is no longer relevant") -- m
                            end

                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_NewLine(ctx)
                            reaper.ImGui_SameLine(ctx, infoTextOffset)
                            
                            local disable = scriptShared --last_shared_text and text == last_shared_text
                            local missingInfo = false
                            if not disable then 
                                missingInfo = not vendor or not product or not creator
                            end

                            if disable or missingInfo then reaper.ImGui_BeginDisabled(ctx) end
                            local btnName = disable and "SCRIPT SHARED!" or "SHARE SCRIPT TO DATABASE"
                            if reaper.ImGui_Button(ctx, btnName, textInputWidth, textInputWidth / 7) then
                                local text = json_text.getSimple()
                                export.createObjectForExport() -- saves the file
                                markMapSaved()
                                if articulation_scripts_library.appendSharedLibraryInChunks(text) then
                                    scriptShared = true
                                    --last_shared_text = text
                                end
                            end 
                            if disable or missingInfo then 
                                reaper.ImGui_EndDisabled(ctx)                              
                            end
                            if missingInfo then 
                                setToolTipFunc("Please fill in all required fields")
                            end
                        
                            reaper.ImGui_EndChild(ctx)
                        end
                        
                        reaper.ImGui_EndTabItem(ctx)
                    else
                        setToolTipFunc(key_commands.useText("tab.sharing", "select tab"))
                    end  
                    
                    
                    --[[
                    openSettingsTab = cmd and reaper.ImGui_IsKeyReleased(ctx, reaper.ImGui_Key_X())
                    settingsTabFlag = openSettingsTab and reaper.ImGui_TabItemFlags_SetSelected() or nil
                    if reaper.ImGui_BeginTabItem(ctx, 'App Settings (cmd+x)',openSettingsTab, settingsTabFlag) then
                       
                    
                        reaper.ImGui_EndTabItem(ctx)
                    end  
                    ]]
                    
                    openMappingsTab = false
                    openSettingsTab = false
                    openNotationTab = false
                    openSharingTab = false
                    reaper.ImGui_EndTabBar(ctx)           
                end
                
                
                
                local hasTrackSelection = reaper.CountSelectedTracks(0) > 0
            
                reaper.ImGui_SetCursorPosY(ctx, windowH - bottomRowSpace())
                buttonsData = {{
                name = "Add script to selected tracks", command = "tracks.addScript", func = function() addmapToSelectedTracks() end,
                disabled = not hasTrackSelection,
                },{
                name = "Update script", command = "tracks.update", func = function() updateMapOnTracks() end, tip = "Update script on all tracks that already have the script", sameLine = true,
                },{
                name = "Embed UI in TCP", triggerName = "Position", command = "tracks.embedUi",
                tip = "UI from articulation script can be shown next to the track name.", sameLine = true,
                func = function() embed_ui.on_selected_tracks() end, -- FX: Show next single FX embedded UI in TCP (selected tracks)
                disabled = not hasTrackSelection,
                },{
                name = "-", triggerName = "EmbedUISize", command = "tracks.uiSmaller", doNotshowShortCut = true,
                tip = "Make embedded UI text smaller.\nHold shift to make all the same size."
                    .. (key_commands.useText("tracks.uiSmaller", "change it from the keyboard")
                        and ("\n" .. key_commands.useText("tracks.uiSmaller", "change it from the keyboard")) or ""),
                sameLine = true,
                func = function() changeArticulationScriptEmbedUiTextSize(false) end,
                },{
                name = "+", triggerName = "EmbedUISize", command = "tracks.uiBigger", doNotshowShortCut = true,
                tip = "Make embedded UI text bigger.\nHold shift to make all the same size."
                    .. (key_commands.useText("tracks.uiBigger", "change it from the keyboard")
                        and ("\n" .. key_commands.useText("tracks.uiBigger", "change it from the keyboard")) or ""),
                sameLine = true,
                func = function() changeArticulationScriptEmbedUiTextSize(true) end,
                }}
                
                for _, data in ipairs(buttonsData) do
                    createMappingButton(data) 
                end

                -- Live preview, after the +/- pair: this table in front of the surfaces,
                -- following it as it is typed. It belongs on this row because everything
                -- on it is about the map leaving this window.
                reaper.ImGui_SameLine(ctx)
                local liveOn = appSettings.livePreview == true
                local pressed, value = reaper.ImGui_Checkbox(ctx, "Live preview", liveOn)
                if pressed then
                    appSettings.livePreview = value
                    saveAppSettings()
                    -- Handed over at once rather than on the next edit, so ticking it has
                    -- a visible answer; and taken back at once when it goes off.
                    if value then writeLivePreview() else live_preview.withdraw() end
                end
                setToolTipFunc("Show this table on the articulation surfaces instead of\n"
                    .. "whatever is on the selected track, and follow it as it is\n"
                    .. "edited -- layers, groups, colours and all.\n\n"
                    .. "Nothing is saved and nothing is put on a track. Clicking an\n"
                    .. "articulation on a surface sends its mappings from here, with\n"
                    .. "any articulation script on the track bypassed while it does.")

                -- The row is on one line now, so it is the widest thing the window always
                -- has to hold: its end decides the smallest the window may be. Measured
                -- after drawing, so it takes effect on the next frame, which is when the
                -- window is sized anyway.
                local rowEndX = reaper.ImGui_GetItemRectMax(ctx)
                local windowX = reaper.ImGui_GetWindowPos(ctx)
                if rowEndX and windowX then
                    bottomRowWidth = math.ceil(rowEndX - windowX)
                end
                
                
                
            end
        end
        
        if popupOkCancelTitle then
            popupOkCancel(popupOkCancelTitle, popupOkCancelDescription, popupOkCancelFunc,
                          popupOkCancelFuncVal, popupOkCancelSaveLabel)
        end
        
        
        if popupOkTitle then
            popupOk(popupOkTitle, popupOkDescription)
        end
        
        -- Nothing is open, so the next thing to open counts as newly opened.
        if not popup then popupShowing = nil end

        if popup and popup ~= "Import Articulation Scripts" then 
            reaper.ImGui_OpenPopup(ctx, "popup")
            -- Only on the frame it opens. This was set every frame, which put the
            -- keyboard back in the first field on every one of them: with a single field
            -- that could not be seen, and with two it would make the second unreachable.
            if popupShowing ~= popup then
                popupFocus = true
                popupShowing = popup
                popupSecondary = ""
                popupStringValue = ""
            end
            posX, posY = reaper.ImGui_GetWindowPos(ctx)
            sizeW, sizeH = reaper.ImGui_GetWindowSize(ctx)
            cursorX, cursorY = reaper.ImGui_GetCursorPos(ctx)

            reaper.ImGui_SetNextWindowBgAlpha(ctx, 0.8) -- Transparent background
            reaper.ImGui_SetNextWindowPos(ctx, posX + sizeW / 2 - 120, posY + sizeH / 2 - 10)
            -- A height of 0 is ImGui's "as tall as what is in it", which is what the
            -- popup with a second field in it wants: a figure typed by hand was taller
            -- than its contents and left a band of empty below them.
            reaper.ImGui_SetNextWindowSize(ctx, 300, popup == "CC" and 0 or 80)

            if reaper.ImGui_BeginPopupContextItem(ctx, "popup", reaper.ImGui_PopupFlags_NoReopen()) then

                -- reaper.ImGui_SetCursorPos(ctx,10, cursorY)
                reaper.ImGui_SetNextItemWidth(ctx, 180)
                if popup == "Name" then
                    reaper.ImGui_Text(ctx, "Write a name for the map:")
                elseif popup == "Art" then
                    reaper.ImGui_Text(ctx, "Amount of new Articulations:")
                elseif popup == "CC" or popup == "CC realtime" then
                    reaper.ImGui_Text(ctx, "Add CC with number:")
                elseif popup == "Increment" then
                    reaper.ImGui_Text(ctx, "Increment value or string with:")
                elseif popup == "Set Velocity" then
                    reaper.ImGui_Text(ctx, "Set velocity for notes to:")
                end
                if popupFocus then
                    reaper.ImGui_SetKeyboardFocusHere(ctx, 0)
                    popupFocus = false
                end

                -- No EnterReturnsTrue on these.
                --
                -- With it, the field answers true only when enter is pressed, and the
                -- text it hands back is the text it was given on every other frame --
                -- so writing that text back kept nothing, and what was typed lived only
                -- inside ImGui until the keyboard left the field and it was dropped.
                -- That is what lost the CC number on tabbing down to the name.
                --
                -- Without it the field hands back what is in it every frame, which is
                -- kept here and given back on the next one, and enter is asked about
                -- separately below -- so it works from either field.
                reaper.ImGui_SetNextItemWidth(ctx, 220)
                if popup == "Name" then
                    _, inputString = reaper.ImGui_InputText(ctx, "##cc", popupStringName or "")
                    if inputString ~= nil then popupStringName = inputString end
                else
                    _, inputString = reaper.ImGui_InputText(ctx, "##cc", popupStringValue or "",
                        reaper.ImGui_InputTextFlags_CharsDecimal())
                    if inputString ~= nil then popupStringValue = inputString end
                end
                local anyFieldFocused = reaper.ImGui_IsItemFocused(ctx)

                -- A CC column is named as it is added, which is the moment anyone knows
                -- what they are adding it for. The same name can be given later from the
                -- heading; this just saves going back for it.
                if popup == "CC" then
                    reaper.ImGui_Text(ctx, "Column called:")
                    reaper.ImGui_SetNextItemWidth(ctx, 220)
                    -- The name the column gets if this is left alone, which is the name
                    -- it would have had anyway -- number and all, as it is typed.
                    local hint = "CC" .. (popupStringValue or "")
                    local _, nameText = reaper.ImGui_InputTextWithHint(ctx, "##ccname",
                        hint, popupSecondary or "")
                    if nameText ~= nil then popupSecondary = nameText end
                    if reaper.ImGui_IsItemFocused(ctx) then anyFieldFocused = true end

                    -- A number already in the table would be added twice, and the second
                    -- one does nothing. Said here rather than left to be discovered.
                    local wanted = tonumber(popupStringValue)
                    if wanted and mapping and mapping["CC" .. wanted] then
                        reaper.ImGui_TextColored(ctx, 0xFF5555FF,
                            "CC " .. wanted .. " is already used")
                    end
                end

                -- Enter accepts, from whichever field has the keyboard.
                newInput = reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Enter())
                        or reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_KeypadEnter())

                if not anyFieldFocused then
                    if not firstPopupFocus then 
                        firstPopupFocus = true
                    else
                        --popupGone = false
                        popup = false
                        firstPopupFocus = false
                    end 
                end

                -- What the number fields need to be entered. CharsDecimal lets "-", "." and
                -- "*" through, which are no number, and a count or a CC is a whole one --
                -- "1.5" would add a column called CC1.5.
                local typedNumber = popup ~= "Name" and tonumber(inputString or "")
                local wantsWhole = popup == "Art" or popup == "CC" or popup == "CC realtime"
                local notANumberYet = popup ~= "Name" and (not typedNumber
                    or (wantsWhole and typedNumber ~= math.floor(typedNumber)))

                if newInput and inputString == "" then
                    popup = false
                elseif newInput and notANumberYet then
                    -- Not taken, and the popup stays open with it, to be put right. Taken
                    -- as it was, comparing it stopped the Creator with an error.
                    newInput = false
                elseif newInput then
                    -- "5.0" is 5: a column is CC5, not CC5.0.
                    inputStringNumber = tonumber(inputString)
                    if inputStringNumber and math.tointeger(inputStringNumber) then
                        inputStringNumber = math.tointeger(inputStringNumber)
                    end
                    if popup == "Name" then
                        if newInput and inputString ~= "" then
                            mapName = inputString
                        end
                    elseif popup == "Art" then
                        if newInput and inputStringNumber > 0 and inputStringNumber < 128 then 
                            lastRowsAmount = #tableInfo + 1
                            -- Where the button's own menu said, when it was asked that
                            -- way, and where a plain press puts them otherwise.
                            addArticulation(inputStringNumber, popupInsertWhere)
                            popupInsertWhere = nil
                        end
                    elseif popup == "CC" or popup == "CC realtime" then
                        -- ensure to not add the same CC twice
                        --[[for _, cc in ipairs(mapping.CC) do
                            if inputStringNumber == cc then
                                newInput = false
                            end
                        end]]
                        local setFocusOnNewMapping = "CC" .. inputStringNumber
                        
                        if popup == "CC" then 
                            if mapping[setFocusOnNewMapping] then
                                newInput = false
                            end
                            if newInput and inputStringNumber >= 0 and inputStringNumber < 128 then
                                mapping[setFocusOnNewMapping] = true
                                modifierSettings[setFocusOnNewMapping] = "Same"
                                tableInfo[setFocusOnNewMapping] = {}
                                -- The name it was given as it was added, if it was given one.
                                local given = tostring(popupSecondary or ""):match("^%s*(.-)%s*$")
                                if given ~= "" then
                                    columnNames = columnNames or {}
                                    columnNames[setFocusOnNewMapping] = given
                                end
                            end
                        elseif popup == "CC realtime" then
                            if not instrumentSettings.realtimeTrigger then instrumentSettings.realtimeTrigger = {} end
                            
                            if instrumentSettings.realtimeTrigger[setFocusOnNewMapping] then
                                newInput = false
                            end
                            
                            if newInput and inputStringNumber >= 0 and inputStringNumber < 128 then
                                table.insert(instrumentSettings.realtimeTrigger, {"CC", inputStringNumber, 0, 127})
                            end
                        end
                    elseif popup == "Increment" then
                        if newInput then
                            if inputStringNumber < -modifierSettingsPopupMax then
                                inputStringNumber = -modifierSettingsPopupMax
                            end
                            if inputStringNumber > modifierSettingsPopupMax then
                                inputStringNumber = modifierSettingsPopupMax
                            end
                            modifierSettings[modifierSettingsPopupName] = inputStringNumber
                        end
                    elseif popup == "Set Velocity" then
                        if newInput then
                            if inputStringNumber < modifierSettingsPopupMin then
                                inputStringNumber = modifierSettingsPopupMin
                            end
                            if inputStringNumber > modifierSettingsPopupMax then
                                inputStringNumber = modifierSettingsPopupMax
                            end
                            if not tableInfo[modifierSettingsPopupName] then
                                tableInfo[modifierSettingsPopupName] = {}
                            end
                            for rowKey, _ in pairs(selectedArticulations) do
                                tableInfo[modifierSettingsPopupName][rowKey] = inputStringNumber
                            end
                        end
                    end

                    popupGone = false
                    popup = false
                end
                reaper.ImGui_EndPopup(ctx)
                
            end 
        end
        
        
        local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
        reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
        
        if reaper.ImGui_BeginPopupModal(ctx, "Overwrite file", nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
            reaper.ImGui_Text(ctx, "Articulation map already exists!\n\nDo you want to create it with a new name?")
            
            if reaper.ImGui_Button(ctx, 'Overwrite', 120, 30) or enter or key_commands.pressed("dialog.overwrite") then
                export.writeFile(overWriteFile_filePath, overWriteFile_text)
                addMap.updateOrAddMapAfterWait()
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            reaper.ImGui_SameLine(ctx)
            setToolTipFunc(key_commands.pressTip("dialog.overwrite", "enter"))

            if reaper.ImGui_Button(ctx, 'Unique file', 120, 30) or key_commands.pressed("dialog.uniqueFile") then
                export.writeFile(overWriteFile_uniqueFilePath, overWriteFile_text)
                addMap.updateOrAddMapAfterWait()
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            reaper.ImGui_SameLine(ctx)
            setToolTipFunc(key_commands.pressTip("dialog.uniqueFile"))

            if reaper.ImGui_Button(ctx, 'Cancel', 120, 30) or escape or key_commands.pressed("dialog.cancel") then
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            setToolTipFunc(key_commands.pressTip("dialog.cancel", "escape"))
            
            reaper.ImGui_EndPopup(ctx)
        end

        if popup == "Import Articulation Scripts" then 
            reaper.ImGui_OpenPopup(ctx, "Import Articulation Scripts")
        end

        local center_x, center_y = reaper.ImGui_Viewport_GetCenter(reaper.ImGui_GetWindowViewport(ctx))
        reaper.ImGui_SetNextWindowPos(ctx, center_x, center_y, reaper.ImGui_Cond_Appearing(), 0.5, 0.5)
        if reaper.ImGui_BeginPopupModal(ctx, "Import Articulation Scripts", nil, reaper.ImGui_WindowFlags_AlwaysAutoResize()) then
            local openSelected
            if not focusedBankToImport then focusedBankToImport = 1 end
            local w = windowW - 32
            
            if reaper.ImGui_BeginChild(ctx, "banksTable", w, 400) then
                for i, bank in ipairs(banksForImport) do
                    if reaper.ImGui_Selectable(ctx, getReabankMapName(bank) .. "##" .. i, i == focusedBankToImport, reaper.ImGui_SelectableFlags_AllowDoubleClick()) then
                        focusedBankToImport = i
                        
                        if focusedBankToImport_lasttime_sel and reaper.time_precise() - focusedBankToImport_lasttime_sel < 0.3 then 
                            openSelected = true
                        end
                        focusedBankToImport_lasttime_sel = reaper.time_precise()
                    end
                    focusedBank = bank
                end
                
                reaper.ImGui_EndChild(ctx)
            end

            if downArrow_pressed then
                focusedBankToImport = focusedBankToImport + 1
                if focusedBankToImport > #banksForImport then 
                    focusedBankToImport = 1 
                end
            end
            if upArrow_pressed then
                focusedBankToImport = focusedBankToImport - 1
                if focusedBankToImport < 1 then 
                    focusedBankToImport = #banksForImport
                end
            end

            if reaper.ImGui_Button(ctx, 'Open selected', 120, 30) or key_commands.pressed("dialog.openSelected") or openSelected then
                importReabankFromTbl(banksForImport[focusedBankToImport])
                reaper.ImGui_CloseCurrentPopup(ctx)
                ImportScripts = false
                focusedBankToImport = nil
                popup = false
            end
            reaper.ImGui_SameLine(ctx)
            setToolTipFunc(key_commands.pressTip("dialog.openSelected"))


            if reaper.ImGui_Button(ctx, 'Cancel', 120, 30) or escape or key_commands.pressed("dialog.cancel") then
                reaper.ImGui_CloseCurrentPopup(ctx)
                ImportScripts = false
                focusedBankToImport = nil
                popup = false
            end
            setToolTipFunc(key_commands.pressTip("dialog.cancel", "escape"))
            reaper.ImGui_SameLine(ctx)



            if reaper.ImGui_Button(ctx, 'Generate Articulation Scripts for all', 240, 30) or key_commands.pressed("dialog.generateAll") then
                local store = deepcopy({tableInfo = tableInfo, mapName = mapName, instrumentSettings = instrumentSettings, mapping = mapping})

                for _, bank in ipairs(banksForImport) do
                    importReabankFromTbl(bank)
                    export.createObjectForExport()
                    markMapSaved()
                end
                resetCreator()
                openArticulationFolder()
                ImportScripts = false
                focusedBankToImport = nil
                popup = false

                tableInfo = store.tableInfo
                mapName = store.mapName
                instrumentSettings = store.instrumentSettings
                mapping = store.mapping
                
                reaper.ImGui_CloseCurrentPopup(ctx)
            end
            setToolTipFunc(key_commands.pressTip("dialog.generateAll"))
                
            reaper.ImGui_EndPopup(ctx)
        end
        
        
        counter = 0
        for _, _ in pairs(selectedArticulations) do counter = counter + 1 end
        multipleSelected = counter > 1
               
               
        --windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        --reaper.ImGui_PopStyleColor(ctx, 4)
        reaper.ImGui_PopStyleVar(ctx, varAmount)
        reaper.ImGui_PopFont(ctx)

        reaper.ImGui_EndChild(ctx)
        dropFiles()

        -- A measurement in hand, over the window: see drawDelayMeasureProgress.
        drawDelayMeasureProgress()
        -- And every articulation being played in turn: see drawPlayAllProgress.
        drawPlayAllProgress()
        -- And names being read off the screen: see drawOcrProgress.
        drawOcrProgress()

        windowW, windowH = reaper.ImGui_GetWindowSize(ctx)
        windowH = windowH - 8
        reaper.ImGui_End(ctx)
    end

    -- The delay measurement's recordings, in a window of their own beside this one.
    drawDelayMeasureWindow()

    -- The key commands, the same way: opened from the app settings.
    if keyCommandsWindowOpen then
        keyCommandsWindowOpen = key_commands.drawWindow(ctx, {
            tip = setToolTipFunc,
            font = font, fontSize = math.ceil(appSettings.fontSize/100 * 16),
        })
    end


        

    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Escape()) then
        -- reaper.JS_Window_SetFocus(focusedWindow)
        if popup then
            popup = false 
            setFocus = focusedItem and math.floor(focusedItem)
            adjust = -1
        else
            -- CONSIDER: MAYBE I'll CHANGE THIS BEHAVIOR
            setFocus = focusedItem and math.floor(focusedItem)
            adjust = -1
        end
    end
    
    --[[
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Z()) and cmd and ctrl then
        tableInfo = undo_redo.undo(tableInfo)
    end
    if reaper.ImGui_IsKeyPressed(ctx, reaper.ImGui_Key_Z()) and cmd and shift and ctrl then
        tableInfo = undo_redo.redo(tableInfo)
    end
    ]]

    --modern_ui.ApplyReaperThemeToImGui_end()
    modern_ui.ending(ctx)
    
    -- The map written out again where it has changed and settled. After the window has
    -- been drawn and closed: this generates a script and puts it on tracks, and that is
    -- not work to do in the middle of laying a table out.
    runLivePreview()

    if firstLoop then 
        --editFirstSelected()
        firstLoop = false
    end
    ----------------------
    -- toolbar settings --
    ----------------------
    if not toolbarSet then
        setToolbarState(true)
        toolbarSet = true
    end

    if open and not closeAppWindow then 
        reaper.defer(loop) 
    else
    end
end

reaper.defer(loop)

reaper.atexit(exit)
