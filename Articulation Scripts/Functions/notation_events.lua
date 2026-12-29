-- @noindex

local export = {}

-- Which articulation a note's length calls for. The switch for it lives here as well as
-- on the web surface, out of the one ExtState both read, so a map does not have one
-- answer on the page and another in here.
local auto_articulation = require("auto_articulation")
local auto_articulation_ui = require("auto_articulation_ui")

-- Whether a note carrying an articulation moves what was chosen, or only what is playing.
-- Read out of the same ExtState the script is told it from, so there is one answer.
local last_selected = require("last_selected")
-- Which MIDI output a controller with motorised faders is sent the selected track's CCs on.
local cc_feedback_ui = require("cc_feedback_ui")
-- Whether REAPER starts the Background Server, which is a line in its startup file.
local startup_action = require("startup_action")

-- What that file said when a Settings menu last opened. Nil until one has.
local startupOn
-- The embedded UI's text size the slider last set, shown while the selected track has no
-- script to read one from.
local embeddedTextSize

-- The server's action, which the line in the startup file runs. These menus are drawn by
-- the server itself, so its file is in the folder serverScriptPath names.
local function startupCommand()
    return startup_action.commandName(serverScriptPath .. "Saxmand_Articulation_Background Server.lua")
end




local function notation_events_settings()    
    reaper.ImGui_SeparatorText(ctx, "Assigning articulation")

    -- First, because it is asked first: a note long enough to be a legato is given the
    -- legato, and only a note this has nothing to say about falls to the one below.
    local autoOn = auto_articulation.storedOn()
    if reaper.ImGui_Checkbox(ctx, "Auto articulation", autoOn) then
        auto_articulation.storeOn(not autoOn)
    end
    setToolTipFunc("Gives a recorded note the articulation its length calls for:\n" ..
        "the short one for a short note, the long one for a long one.\n\n" ..
        "The map's AA column says which articulation is which, and the Creator's\n" ..
        "instrument settings can turn this off for one script. Asked before\n" ..
        '"Add current articulation to new notes", which decides the notes this\n' ..
        "leaves alone -- and notes drawn or stepped in, whose length was never played.")

    -- The same switch for the track in front of you, which beats both this one and the
    -- script's own setting. instrumentSettings is the map on the track, as the reader
    -- last read it.
    auto_articulation_ui.trackSwitch(ctx, track, {
        tip = setToolTipFunc,
        instrumentSettings = instrumentSettings,
    })

    if reaper.ImGui_BeginMenu(ctx, "Auto articulation settings") then
        auto_articulation_ui.rows(ctx, { tip = setToolTipFunc })
        reaper.ImGui_EndMenu(ctx)
    else
        auto_articulation_ui.closed()
    end
    setToolTipFunc("The note lengths the four kinds are divided by, and the words an\n" ..
        "articulation's name is looked for under where it has no icon.")

    -- What a note played live comes out as. A note off the timeline carries its own
    -- articulation and is unaffected either way; this is about the ones that do not.
    local stayOn = last_selected.storedOn()
    if reaper.ImGui_Checkbox(ctx, "Stay on last selected articulation", stayOn) then
        last_selected.storeOn(not stayOn)
    end

    -- Beside it, because it is about the same pair of articulations: whether the one that
    -- is sounding is marked where it is not the one you chose. Only the bars -- what the
    -- keyboard plays is the switch to its left.
    reaper.ImGui_SameLine(ctx)
    local indicating = last_selected.indicating()
    if reaper.ImGui_Checkbox(ctx, "Indicate playing articulation", indicating) then
        last_selected.storeIndicating(not indicating)
    end
    setToolTipFunc("Bars down each side of an articulation show what the recording is\n" ..
        "playing, where that is not the one you chose.\n\n" ..
        "Turning this off leaves the articulation you chose highlighted as it\n" ..
        "always is, and stops marking the other one. What the keyboard plays\n" ..
        "does not change -- that is the switch beside this one.")
    setToolTipFunc("A note played live comes out as the articulation you chose, whatever\n" ..
        "the recording playing under it is on.\n\n" ..
        "Choose Legato, play a phrase that ends on a Staccato, then play the\n" ..
        "keyboard: with this on you get the Legato. With it off the recording\n" ..
        "leaves the script wherever it ended, which is what it used to do.\n\n" ..
        "The surfaces mark the two apart: the articulation you chose is the\n" ..
        "highlighted one, and bars either side of a button show what is playing.")

    if reaper.ImGui_Checkbox(ctx, "Add current articulation to new notes", settings.add_current_articulation_to_new_notes) then
        settings.add_current_articulation_to_new_notes = not settings.add_current_articulation_to_new_notes
        saveSettings()
    end
    setToolTipFunc("This will automatically add notation events to notes that are being added.\nThis only affects the midi editor.")
    
    if reaper.ImGui_Checkbox(ctx, "Add current articulation to notes without articulations", settings.add_current_articulation_to_notes_without_articulations) then
        settings.add_current_articulation_to_notes_without_articulations = not settings.add_current_articulation_to_notes_without_articulations
        saveSettings()
    end
    setToolTipFunc("When focus moves away from an item, this adds the currently selected articulation (from the FX sliders) to any note that doesn't already have articulation text.")

    if reaper.ImGui_Checkbox(ctx, "Remove articulation text when articulation script is removed", settings.remove_articulation_text_on_script_removal) then
        settings.remove_articulation_text_on_script_removal = not settings.remove_articulation_text_on_script_removal
        saveSettings()
    end
    setToolTipFunc("When the articulation script FX is removed from a track, this removes the articulation text from every note on every item on that track.")

    if reaper.ImGui_Checkbox(ctx, "Remove articulation text not matching the articulation script", settings.remove_non_matching_articulation_text) then
        settings.remove_non_matching_articulation_text = not settings.remove_non_matching_articulation_text
        saveSettings()
    end
    setToolTipFunc("When focus moves away from an item, this removes any articulation text that no longer matches the track's articulation script (including when the track has no articulation script at all).")

    reaper.ImGui_SetNextItemWidth(ctx, 60)
    local clicksChanged, newClicks = reaper.ImGui_SliderInt(ctx, "Clicks to set all notes when take is focused", settings.clicks_to_set_take_articulations or 1, 1, 3)
    if clicksChanged then
        settings.clicks_to_set_take_articulations = newClicks
        saveSettings()
    end
    setToolTipFunc("Number of consecutive clicks on the same articulation (within 1 second) required to overwrite all notes in a take.\n1 = immediate (default).")

    if reaper.ImGui_Checkbox(ctx, "Razor sets articulations on all notes in items", settings.razor_sets_articulations_on_all_notes_in_items) then
        settings.razor_sets_articulations_on_all_notes_in_items = not settings.razor_sets_articulations_on_all_notes_in_items
        saveSettings()
    end
    setToolTipFunc("With this off, a razor area sets the articulation on the notes that START inside it, so a note whose tail reaches into the area is left alone.\nWith it on, the area only picks which items are meant and every note in those items is set.")

    reaper.ImGui_SeparatorText(ctx, "Text events")
    if reaper.ImGui_Checkbox(ctx, "Mirror notation articulations to text events", settings.mirror_notation_articulations_to_text_events) then
        settings.mirror_notation_articulations_to_text_events = not settings.mirror_notation_articulations_to_text_events
        saveSettings()
    end
    setToolTipFunc("This will generate text events that shows in their own lane, whenever there's a new notation articulation (so you won't see repeated ones).\nThe text events can also be shown on the media item in the main window and offers a simpler overview")

    if reaper.ImGui_Checkbox(ctx, "Mirror notation dynamics to text events", settings.mirror_notation_dynamics_to_text_events) then
        settings.mirror_notation_dynamics_to_text_events = not settings.mirror_notation_dynamics_to_text_events
        saveSettings()
    end
    setToolTipFunc("This will generate text events that shows in their own lane, whenever there's a new notation dynamic (so you won't see repeated ones).\nThe text events can also be shown on the media item in the main window and offers a simpler overview")

    reaper.ImGui_SeparatorText(ctx, "Overlays")
    if reaper.ImGui_Checkbox(ctx, "Draw delay lines on Piano Roll", settings.draw_delay_lines_on_piano_roll) then
        settings.draw_delay_lines_on_piano_roll = not settings.draw_delay_lines_on_piano_roll
        saveSettings()
    end
    setToolTipFunc("This will draw custom lines showing the delay amount of a note, if the articulation attached uses a delay.")
end



-- What Options holds for a track whose notes belong to Instrument X.
--
-- Everything below this is about an articulation script, and a linked track has none --
-- its articulations are the instrument's, over there. So this stands in place of it
-- rather than beside it, and the one thing both have is a way out to the full settings.
local function instrumentXOptions(linked, instrumentX)
    local core = instrumentX.core
    reaper.ImGui_SeparatorText(ctx, "Instrument X")

    local status = reaper.GetExtState(core.SECTION, "status_" .. reaper.GetTrackGUID(track))
    reaper.ImGui_TextWrapped(ctx, status ~= "" and status
        or ("Linked to '" .. core.display_name(linked) .. "'"))

    reaper.ImGui_Spacing(ctx)

    -- The two directions, which is what anybody opens this for. Left as the words the
    -- link itself uses -- the service reads them straight off this track's own command.
    local function send(command)
        reaper.SetExtState(core.SECTION, "cmd_" .. reaper.GetTrackGUID(track),
            command .. "|" .. linked, false)
    end
    if reaper.ImGui_Selectable(ctx, "Pull from Instrument X") then send("pull") end
    setToolTipFunc("Replace this track's notes with what Instrument X has.")
    if reaper.ImGui_Selectable(ctx, "Push to Instrument X") then send("push") end
    setToolTipFunc("Replace Instrument X's notes with what is on this track.")

    reaper.ImGui_Separator(ctx)
    if reaper.ImGui_Selectable(ctx, "Instrument X settings...") then
        -- Asked for here and drawn at the end of the surface's own window: a menu opened
        -- from inside this one would belong to it and close with it.
        instrumentX.request()
    end
    setToolTipFunc("The link's own menu: which track it is linked to, the offset,\nwhat new notes get, and the lanes that are mirrored.")
end

-- Converting between the score's notation and this package's own articulation text.
--
-- Loaded through pcall, so a package missing notation_convert or the grid it reads goes
-- without the Notation submenu rather than with a script that will not start. The same way
-- export.lua asks for the grid.
local okConvert, notation_convert = pcall(require, "notation_convert")
if not okConvert then notation_convert = nil end

-- Articulation text to notation and back go by the Notation grid, which is filled in on the
-- Creator's Notation tab, and the Creator shows that tab only on a development machine.
-- Anywhere else there is no tab to fill the grid in, so the two are offered only where the
-- tab is. A development machine is told the way the Creator tells it: by where the scripts
-- are.
local onDevMachine = (debug.getinfo(1, "S").source or ""):match("jesperankarfeldt") ~= nil

-- Asked for a layer's name. The server has this as a global too, but a module that stands
-- on a global stops working the moment anything else loads it.
local dynamic_layers = require("dynamic_layers")

-- What the last conversion did, shown under the buttons until the next one. A conversion
-- that writes nothing is the commonest outcome on a map whose grid is still empty, and a
-- menu that said nothing at all about it looks broken. Kept rather than cleared on close:
-- the thing somebody wants to read it for is "did that do anything", and the answer is worth
-- having on the second look as well as the first.
local lastConversion = nil

-- How a score's dynamics are played, which is the person's taste and kept with them rather
-- than in a script -- and, beside it, whether the script on this track has rules of its own
-- or is being read by the defaults, since that is the other half of what a conversion does.
local DYNAMICS_SETTING_TEXT = {
    easeBeats    = { "Change between dynamics (beats)",
                     "A change of level with no hairpin is eased in over this long before\nit, rather than jumped to. 0 is a jump." },
    stepBy       = { "Hairpin with no target moves (levels)",
                     "How far a hairpin goes where the score writes no dynamic at its end." },
    arriveBeats  = { "Target within (beats) of hairpin end",
                     "A dynamic written this soon after a hairpin ends is what the\nhairpin arrives at." },
    leadBeats    = { "First dynamic set early (beats)",
                     "The first level is set this far ahead of where it is written, for an\ninstrument that plays ahead of the beat. 0 is where it is written." },
    startLevel   = { "Starting dynamic when none is written",
                     "Where a hairpin or an accent is taken to start from when the score\nhas said no dynamic yet." },
    velocities   = { "Set note velocities from the curve",
                     "Each note gets the velocity the map's velocity row has at the\ndynamic the curve is at where the note starts." },
    linkVelocity = { "Velocity follows the main CC",
                     "Velocities are set by the numbers of the script's first CC row\nrather than its Velocity column. A script can be set to do this\nitself, on its Dynamics page; either one is enough." },
    noteAccents  = { "Read accents on notes (>)",
                     "An accent drawn over a note is played as a short rise in dynamic,\nby the rule on the script's Dynamics page. Untick to leave them\nto the articulation alone." },
    similar      = { "Repeated hairpins repeat the same move",
                     "A hairpin following another of the same direction, with no dynamic\nwritten between them, starts back where the first did and arrives\nwhere it arrived -- rather than going a further step on." },
    similarBeats = { "...when they start within (beats)",
                     "How close together, start to start, two hairpins have to be to count\nas the same one again." },
}

local function dynamicsSettingsMenu()
    local okMidi, toMidi = pcall(require, "dynamics_to_midi")
    local okModel, model = pcall(require, "notation_dynamics")
    if not (okMidi and okModel) then return end
    if not reaper.ImGui_BeginMenu(ctx, "Dynamics settings") then return end

    -- What this track's script says, which the conversion reads before any of the below.
    local dynamics = model.of(instrumentSettings)
    reaper.ImGui_TextColored(ctx, 0x999999FF, model.isSet(instrumentSettings)
        and "Numbers: this script's own."
        or "Numbers: the standard table -- this script sets none.")
    reaper.ImGui_TextColored(ctx, 0x999999FF, model.accentsSet(dynamics)
        and "Accents: this script's own rules."
        or "Accents: the default rules -- this script sets none.")
    local off = {}
    for _, token in ipairs(model.ACCENTS) do
        if token ~= model.NOTE_ACCENT and not model.accentRule(dynamics, token).on then
            off[#off + 1] = token
        end
    end
    -- Whether an accent over a note does anything takes both: the script playing them and
    -- the person having them read.
    local noteRule = model.accentRule(dynamics, model.NOTE_ACCENT)
    reaper.ImGui_TextColored(ctx, 0x999999FF, "Accents on notes (>): " ..
        ((not noteRule.on) and "not used -- switched off in this script."
            or (not toMidi.settings().noteAccents) and "not used -- switched off below."
            or ("used: " .. model.accentChoiceLabel(noteRule.hit) .. ", then " ..
                model.accentChoiceLabel(noteRule.settle) ..
                ((not noteRule.onLegato and not noteRule.onShort) and " -- not under slurs or on staccato notes"
                    or (not noteRule.onLegato) and " -- not under slurs"
                    or (not noteRule.onShort) and " -- not on staccato notes" or "") .. ".")))
    if model.velocityLinked(dynamics) then
        reaper.ImGui_TextColored(ctx, 0x999999FF, "Velocity: linked to the main CC by this script.")
    end
    if #off > 0 then
        reaper.ImGui_TextColored(ctx, 0x999999FF, "Switched off: " .. table.concat(off, ", ") .. ".")
    end
    setToolTipFunc("Both are set on the Dynamics page of the script, in the Creator.")
    reaper.ImGui_Separator(ctx)

    local now = toMidi.settings()
    for _, setting in ipairs(toMidi.SETTINGS) do
        local words = DYNAMICS_SETTING_TEXT[setting.key] or { setting.key, "" }
        local value = now[setting.key]
        if setting.kind == "flag" then
            if reaper.ImGui_Checkbox(ctx, words[1], value and true or false) then
                toMidi.setSetting(setting.key, not value)
            end
        elseif setting.kind == "level" then
            reaper.ImGui_SetNextItemWidth(ctx, 90)
            if reaper.ImGui_BeginCombo(ctx, words[1], model.LABELS[value] or tostring(value)) then
                for _, level in ipairs(model.LEVELS) do
                    if reaper.ImGui_Selectable(ctx, model.LABELS[level], level == value) then
                        toMidi.setSetting(setting.key, level)
                    end
                end
                reaper.ImGui_EndCombo(ctx)
            end
        elseif setting.kind == "count" then
            reaper.ImGui_SetNextItemWidth(ctx, 90)
            local changed, to = reaper.ImGui_SliderInt(ctx, words[1], math.floor(value),
                setting.min, setting.max)
            if changed then toMidi.setSetting(setting.key, to) end
        else
            reaper.ImGui_SetNextItemWidth(ctx, 90)
            local changed, to = reaper.ImGui_SliderDouble(ctx, words[1], value,
                setting.min, setting.max, "%.2f")
            if changed then toMidi.setSetting(setting.key, to) end
        end
        setToolTipFunc(words[2])
    end

    reaper.ImGui_Separator(ctx)
    local changed = toMidi.settingsChanged()
    reaper.ImGui_TextColored(ctx, 0x999999FF, changed
        and "Some of these are set away from their defaults."
        or "All at their defaults.")
    if reaper.ImGui_Button(ctx, "Reset to defaults") then
        toMidi.resetSettings()
    end
    setToolTipFunc("Puts every setting on this menu back. The script's own numbers and\n" ..
        "accent rules are not touched -- those are reset on its Dynamics page.")
    reaper.ImGui_EndMenu(ctx)
end

local function notationConverting(midi_editor)
    if not notation_convert then return end

    reaper.ImGui_Separator(ctx)

    local ctxForTrack, why = notation_convert.contextFor(track, readArticulationScript)
    if not ctxForTrack then
        reaper.ImGui_TextColored(ctx, 0x888888FF, why or "No articulation script.")
        return
    end

    -- The map's own settings, which is where its dynamics live. Set AFTER contextFor rather
    -- than handed to it: readArticulationScript assigns this global as it reads, so passing
    -- it as an argument would pass whatever the previous track left -- the argument is
    -- evaluated before the read that refreshes it.
    ctxForTrack.instrumentSettings = instrumentSettings

    -- A name for a layer, so a report can say "no marking for Dynamics on Soft" rather than
    -- naming a number the person never sees anywhere else.
    local function layerName(number)
        return dynamic_layers.storedName(ctxForTrack.layerInfo, number)
    end

    local function convert(what)
        -- take is the server's own: the take the focus is on, which for an item opened
        -- inline is the only way to reach it. Selected items still come first.
        local takes = notation_convert.takes(midi_editor, take)
        if #takes == 0 then
            lastConversion = { what = what, said = (notation_convert.UNDO[what] or "Notation")
                .. ": nothing selected and no take open." }
            return
        end
        -- A context per take, read from the track that take is on -- not ctxForTrack,
        -- which is the map the surface is showing. Selecting an item does not select its
        -- track, so a conversion run from here acts on notes whose map is read fresh for
        -- them. instrumentSettings is picked up straight after each read, since the
        -- reader assigns that global as it goes.
        local report = notation_convert.run(what, function(oneTake)
            local onTrack = reaper.GetMediaItemTake_Track(oneTake)
            local takeCtx = onTrack
                and notation_convert.contextFor(onTrack, readArticulationScript)
            if takeCtx then takeCtx.instrumentSettings = instrumentSettings end
            return takeCtx
        end, takes)
        lastConversion = { what = what,
                           said = (notation_convert.UNDO[what] or "Notation") .. ": " ..
                               notation_convert.summary(what, report, layerName) }
    end

    -- NoAutoClosePopups on every one of these: a conversion answers with a line saying
    -- what it did, and that line is drawn at the bottom of this very menu. A Selectable
    -- closes its popup by default, so without the flag the answer was written to a menu
    -- that had already gone -- the person saw a menu shut and nothing else, whether it
    -- had converted fifty notes or found nothing to work on.
    if onDevMachine then
        if reaper.ImGui_Selectable(ctx, "Articulation text to notation", false,
                reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
            convert("toNotation")
        end
        setToolTipFunc("Reads each note's articulation name and marks the score with whatever\n" ..
            "the Notation grid says would ask for it -- a staccato, a marcato, a pizz.\n" ..
            "on the staff.\n\n" ..
            "The name comes off as it is read, the same way the markings do going the\n" ..
            "other way. A note that says marcato and is also named Long / Marcato says\n" ..
            "it twice.\n\n" ..
            "Every note it touches comes out with a staff and a stem, read or not --\n" ..
            "what REAPER engraves itself, and what a MusicXML export carries on every\n" ..
            "note. A note holding only those has said nothing, which is the Default row.\n\n" ..
            "Legato passages get their slurs: a marking of its own is written even\n" ..
            "where the Default row already says the same thing.\n\n" ..
            "Selected notes where there are any, every note in the take where there\n" ..
            "are none. Selected items first, then the open editor's take, then the\n" ..
            "take being focused -- an item opened inline needs no editor.")

        if reaper.ImGui_Selectable(ctx, "Notation to articulation text", false,
                reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
            convert("toText")
        end
        setToolTipFunc("Reads the markings on each note -- and whatever staff state is standing\n" ..
            "over it -- and writes the articulation name the Notation grid resolves\n" ..
            "them to, exactly as the generated script would.\n\n" ..
            "A layer no marking names keeps what its slider is on, which is what\n" ..
            "makes the grid additive.\n\n" ..
            "The markings come off as they are read: what they said is in the name\n" ..
            "now, and a note carrying both says it twice.\n\n" ..
            "The engraving comes off with them -- staff, stem, beam, notehead, voice.\n" ..
            "The generated script reads these events as articulation text, so a stem\n" ..
            "sitting in one is read as something the score said. This is the direction\n" ..
            "that ends at the sampler; the other one writes the part.")
    end

    if reaper.ImGui_Selectable(ctx, "Strip all articulation text", false,
            reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
        convert("strip")
    end
    setToolTipFunc("Takes the articulation text off and leaves the markings and the\n" ..
        "engraving. For a take on its way out to a score or MusicXML, where a\n" ..
        "name drawn above the staff is not what anybody wants in a part.")

    if reaper.ImGui_Selectable(ctx, "Strip all notation text", false,
            reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
        convert("stripNotation")
    end
    setToolTipFunc("The other way round: takes the score's markings off -- the\n" ..
        "articulations, the ornaments, the slurs -- and leaves the articulation\n" ..
        "text and the engraving.\n\n" ..
        "Stems, beams, noteheads and voices are not notation text and stay. For\n" ..
        "everything, including those, use Remove all notation.")

    reaper.ImGui_Separator(ctx)

    if reaper.ImGui_Selectable(ctx, "Remove all notation", false,
            reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
        convert("removeNotation")
    end
    setToolTipFunc("Takes every notation event off the notes: the markings, the\n" ..
        "engraving and any articulation text with them.\n\n" ..
        "The staff texts go too -- a pizz. written on the staff is notation and is\n" ..
        "on no note at all. Where only some notes are selected, only the states\n" ..
        "standing over those notes go.\n\n" ..
        "REAPER has an action of its own for this, but it needs a MIDI editor\n" ..
        "open and only ever means the selected notes. This one works wherever a\n" ..
        "take can be reached, and where no note is selected it means all of them.")

    reaper.ImGui_Separator(ctx)

    if reaper.ImGui_Selectable(ctx, "Generate dynamic markings from MIDI", false,
            reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
        convert("dynamics")
    end
    setToolTipFunc("Reads the CC1 lane -- or whichever lane the map's Dynamics tab names,\n" ..
        "or the note velocities where there is no lane -- and writes the dynamic\n" ..
        "markings it holds: f, mp, a crescendo with a length, and so on.\n\n" ..
        "A step is a new dynamic; a slow move is a hairpin; a wobble is neither.\n\n" ..
        "A map that sets no dynamics is read with the standard numbers, which are\n" ..
        "the ones the Dorico importer has always used. The dynamics already in the\n" ..
        "take are replaced, so running it twice gives one set.")

    if reaper.ImGui_Selectable(ctx, "Dynamic markings to CC", false,
            reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
        convert("dynamicsToCC")
    end
    setToolTipFunc("The other way round: reads the dynamic markings in the take -- from a\n" ..
        "MusicXML import, or written by hand -- and writes them into the CC lane the\n" ..
        "map's Dynamics tab names. Every CC it names, each by its own numbers; CC1\n" ..
        "by the standard numbers where the map sets none.\n\n" ..
        "A level sets the lane. A hairpin ramps to the level written at its end, or\n" ..
        "one level on where nothing is written there -- and cresc. or dim. written\n" ..
        "as text runs until the next marking.\n\n" ..
        "A change of level is eased in over the half beat before it, and the first\n" ..
        "level is set a beat early, for an instrument that plays ahead of the beat.\n\n" ..
        "fp, sfz and the other accents are played by the rules on the script's\n" ..
        "Dynamics page, or the defaults where it sets none. Each note's velocity is\n" ..
        "set from the same curve.\n\n" ..
        "The lane's old points are replaced, on the whole take. The markings stay.\n" ..
        "How long, how far and whether velocities are set is under Dynamics settings.")

    dynamicsSettingsMenu()

    if reaper.ImGui_Selectable(ctx, "Remove dynamic markings", false,
            reaper.ImGui_SelectableFlags_NoAutoClosePopups()) then
        convert("removeDynamics")
    end
    setToolTipFunc("Takes the dynamic markings off and leaves everything else.\n\n" ..
        "Hairpins go with them: a crescendo is a dynamic event carrying a length,\n" ..
        "so there is no half of this to do.\n\n" ..
        "The whole take, not the selected notes -- a dynamic sits on the staff and\n" ..
        "has no note to be selected with.")

    if lastConversion then
        reaper.ImGui_Spacing(ctx)
        reaper.ImGui_PushTextWrapPos(ctx, reaper.ImGui_GetCursorPosX(ctx) + 340)
        reaper.ImGui_TextColored(ctx, 0x999999FF, lastConversion.said)
        reaper.ImGui_PopTextWrapPos(ctx)
    end
end

function export.options()
    if reaper.ImGui_BeginMenu(ctx, "Options") then
        menuOpen = true
        local midi_editor = reaper.MIDIEditor_GetActive()

        local instrumentX = require("instrument_x_setup")
        -- No link is read where the link is held back (core.is_enabled), so Options is
        -- the script's own menu and nothing else.
        local linked = instrumentX.core.is_enabled() and track and instrumentX.core.get_link(track)
        if linked and linked ~= "" then
            instrumentXOptions(linked, instrumentX)
            reaper.ImGui_EndMenu(ctx)
            return
        end
        
        if midi_editor then
            if reaper.ImGui_BeginMenu(ctx, "View") then
                
                local show = reaper.GetToggleCommandStateEx(32060, 42101) == 1
                if reaper.ImGui_Checkbox(ctx, "Show notation text on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 42101) --View: Show notation text on notes 
                end
                
                local show = reaper.GetToggleCommandStateEx(32060, 40040) == 1
                if reaper.ImGui_Checkbox(ctx, "Show velocity handles on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 40040) --View: Show velocity handles on notes
                end
                
                local show = reaper.GetToggleCommandStateEx(32060, 40045) == 1
                if reaper.ImGui_Checkbox(ctx, "Show note names on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 40045) --View: Show note names on notes
                end
                
                
                local show = reaper.GetToggleCommandStateEx(32060, 40632) == 1
                if reaper.ImGui_Checkbox(ctx, "Show velocity numbers on notes", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 40632) --View: Show velocity numbers on notes
                end
                
                reaper.ImGui_Separator(ctx)
                
                
                local show = reaper.GetToggleCommandStateEx(32060, 42472) == 1
                if reaper.ImGui_Checkbox(ctx, "Only show CCs on channels of selected notes (MPE mode)", show) then
                    reaper.MIDIEditor_OnCommand(midi_editor, 42472) --Options: only show CCs on channels of selected notes (MPE mode) 
                end
            
            
                reaper.ImGui_EndMenu(ctx)
            end
        
        
        else
            -- A note, not an option: grey, as the menus' other notes are.
            reaper.ImGui_TextDisabled(ctx, "Open midi editor to see midi editor options")
        end

        -- Notation sits outside the editor check that the View options are behind.
        --
        -- Nothing on it needs an editor: converting works from the selected items and only
        -- falls back to the editor's take where none are selected (notation_convert.takes),
        -- so an item focused in the arrange view or opened inline is the usual way to reach
        -- this -- and behind that check the menu was missing exactly when it was wanted.
        --
        -- The one entry that IS a MIDI editor action of REAPER's own still asks for an
        -- editor, because there is nothing to send the command to without one. Where there
        -- is neither an editor nor a converter there is nothing to put on the menu, so it
        -- is not offered rather than offered empty.
        -- Nothing on here asks for a MIDI editor any more. REAPER's own remove-all did --
        -- there is nothing to send MIDIEditor_OnCommand to without one -- and it has been
        -- replaced with one of this package's own, which works from a selected item or an
        -- inline editor as the rest of the menu does.
        if notation_convert and reaper.ImGui_BeginMenu(ctx, "Notation") then
            notationConverting(midi_editor)

            reaper.ImGui_EndMenu(ctx)
        end


        notation_events_settings()    
                    
        reaper.ImGui_EndMenu(ctx)
    end
end

-- The part of every surface's Settings menu that is not about the surface: under Others,
-- each in a submenu of its own -- the articulation scripts, the Stream Deck, the controller
-- -- then the app's own settings. The surface's own settings are above it, under a heading
-- of its own.
function export.others()
    reaper.ImGui_SeparatorText(ctx, "Others")
    
    if reaper.ImGui_BeginMenu(ctx, "Set all Articulation Scripts") then
        local sliderName = "Trigger articulation on every note" --"Negative delay when not enough time"
        local firstSelectedTrackValue = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
        reaper.ImGui_TextColored(ctx, 0x777777FF, sliderName)
        local selectionTypes = {"Off", "On"}
        for i, s in ipairs(selectionTypes) do
            if reaper.ImGui_RadioButton(ctx, s .. "##"..sliderName, firstSelectedTrackValue == i - 1) then
                change_articulation.setSliderOnArticulationScripts_allTracks(sliderName, i - 1)
            end
            setToolTipFunc("You can choose to trigger articulation on every note input. Might be useful for some articulations.")
            if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end                                
        end 

        -- In the place Force Delay had, which it replaced in the scripts too. Matched by the
        -- slider's label, as the one above is; a script generated before it has no such slider,
        -- and is passed over.
        local sliderName = "Notes with no articulation uses last"
        local firstSelectedTrackValue = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
        reaper.ImGui_TextColored(ctx, 0x777777FF, sliderName)
        local selectionTypes = {"Off", "On"}
        for i, s in ipairs(selectionTypes) do
            if reaper.ImGui_RadioButton(ctx, s .. "##"..sliderName, firstSelectedTrackValue == i - 1) then
                change_articulation.setSliderOnArticulationScripts_allTracks(sliderName, i - 1)
            end
            setToolTipFunc("On, a note with no articulation of its own is played with the last\n" ..
                "one played, so an articulation sticks until something changes it --\n" ..
                "a note carrying another, or a choice on a surface. It keeps that\n" ..
                "articulation's delay too.\n\n" ..
                "Off, such a note goes back to the articulation you chose, as\n" ..
                '"Stay on last selected articulation" has it.\n\n' ..
                "Needs the script generated again to have the slider.")
            if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end
        end

        -- Matched by label as the two above are. Only a script with the Delay column has
        -- the slider, so a script without one is passed over, as is one generated before it.
        local sliderName = "Move note off with negative delay"
        local firstSelectedTrackValue = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
        reaper.ImGui_TextColored(ctx, 0x777777FF, sliderName)
        local selectionTypes = {"Off", "On"}
        for i, s in ipairs(selectionTypes) do
            if reaper.ImGui_RadioButton(ctx, s .. "##"..sliderName, firstSelectedTrackValue == i - 1) then
                change_articulation.setSliderOnArticulationScripts_allTracks(sliderName, i - 1)
            end
            setToolTipFunc("On, a note its Negative Delay sends early stops that much earlier\n" ..
                "too, so the whole note moves and keeps the length it was written at.\n" ..
                "Where the next note starts before it ends, as in a legato, it keeps\n" ..
                "the overlap you wrote, so the legato still connects.\n\n" ..
                "Off, it stops where it is written, and is longer by the delay.\n\n" ..
                "Only scripts with Negative Delay have it, and only once generated again.")
            if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end
        end

        -- The text on the scripts' own UI, the one "Embed UI in TCP" puts in the track panel
        -- and the mixer. A hidden slider named Text Size, found by its label as the ones
        -- above are; a script generated before it existed is passed over.
        --
        -- Set on every track's script while it is dragged, so the panels change under the
        -- mouse, and without an undo point for each step of the drag -- the Creator's own
        -- -/+ for it makes none either.
        local sliderName = "Text Size"
        -- On its own first, as the reads above are: the lookup answers the slider's range
        -- after its value, which tonumber would take for a number base.
        local size = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
        reaper.ImGui_TextColored(ctx, 0x777777FF, "Text size of the embedded UI")
        reaper.ImGui_SetNextItemWidth(ctx, 150)
        local changed, newSize = reaper.ImGui_SliderInt(ctx, "##" .. sliderName,
            math.floor(tonumber(size) or embeddedTextSize or 16), 4, 40)
        if changed then
            embeddedTextSize = newSize
            for i = 0, reaper.CountTracks(0) - 1 do
                change_articulation.setSliderOnArticulationScripts(reaper.GetTrack(0, i), sliderName, newSize)
            end
        end
        setToolTipFunc("How big the text is on the UI every articulation script shows in the\n" ..
            "track panel and the mixer (the Creator's Embed UI in TCP).\n\n" ..
            "Shows the selected track's size, and sets every script in the project.")

        -- Hidden for now: the full negative delay is always used, and the generator writes
        -- the slider out commented, so there is nothing here to set. Left commented so it can
        -- come back with it.
        --[[
        local sliderName = "enough time" --"Negative delay when not enough time"
        local firstSelectedTrackValue = change_articulation.findParamWithNameValue(track, fxNumber, sliderName)
        reaper.ImGui_TextColored(ctx, 0x777777FF, "Negative delay when start playing too close to note")
        local selectionTypes = {"Full negative delay", "Use playstart to note, amount", "Do not delay"}
        for i, s in ipairs(selectionTypes) do
            if reaper.ImGui_RadioButton(ctx, s, firstSelectedTrackValue == i - 1) then
                change_articulation.setSliderOnArticulationScripts_allTracks(sliderName, i - 1)
            end
            setToolTipFunc("If your articulation is using Negative Delay, and you play closer to the note than the negative delay, choose what amount should delay.\nThis option is only relevant if you script contains Delay. This also affects rendering if there's no 'pre-roll' before notes with negative delay.\nThis will set all Articulation scripts")
            if i < #selectionTypes then reaper.ImGui_SameLine(ctx) end                                
        end
        ]]
        reaper.ImGui_EndMenu(ctx)
    end

    if sd_installed and reaper.ImGui_BeginMenu(ctx, "Streamdeck") then

        reaper.ImGui_SetNextItemWidth(ctx, 150)
        ret, settings.streamdeck_fontSize = reaper.ImGui_SliderInt(ctx, "Font size", settings.streamdeck_fontSize, 10, 60)
        if ret then     
            reaper.SetExtState("articulationMap", "streamdeck_fontSize", settings.streamdeck_fontSize, true)            
            saveSettings()
        end

        reaper.ImGui_SetNextItemWidth(ctx, 150)
        ret, settings.streamdeck_borderWidth = reaper.ImGui_SliderInt(ctx, "Border width", settings.streamdeck_borderWidth, 2, 20)
        if ret then     
            reaper.SetExtState("articulationMap", "streamdeck_borderWidth", settings.streamdeck_borderWidth, true)            
            saveSettings()
        end
        
        if reaper.ImGui_Button(ctx, (plugin_installed and "Update" or "Install") .. " stream deck plugin") then
            streamdeck.install_plugin()
        end

        reaper.ImGui_EndMenu(ctx)
    end
    -- Hardware, as the Stream Deck above is: one output for every surface, set here. A
    -- submenu of its own already.
    cc_feedback_ui.menu(ctx, { settings = settings, save = saveSettings, tip = setToolTipFunc })

    if reaper.ImGui_Checkbox(ctx, "Show tooltip for articulation buttons", settings.show_tooltip_for_articaultion_buttons) then
        settings.show_tooltip_for_articaultion_buttons = not settings.show_tooltip_for_articaultion_buttons
        saveSettings()
    end
    setToolTipFunc("Disable to not see tooltip when hovering an articulation buttons")

    reaper.ImGui_SeparatorText(ctx, "App settings")

    -- Read out of REAPER's startup file as the menu opens, not on every frame it is open:
    -- it is a file on disk, and nothing but this box changes it while the menu is up. A
    -- line of ours from before, which did not say it was REAPER starting the server, is put
    -- right as it is read, or the Articulations List would not be opened again.
    if startupOn == nil or reaper.ImGui_IsWindowAppearing(ctx) then
        local command = startupCommand()
        startup_action.bringUpToDate(command)
        startupOn = startup_action.isOn(command)
    end
    if reaper.ImGui_Checkbox(ctx, "Start the Background Server with REAPER", startupOn) then
        local command = startupCommand()
        startup_action.set(command, not startupOn)
        -- What the file says now rather than what was asked, so a file that could not be
        -- written leaves the box as it was.
        startupOn = startup_action.isOn(command)
    end
    setToolTipFunc("Starts the Background Server as REAPER starts, so everything it does\n" ..
        "is running before a surface is opened. The Articulations List is opened\n" ..
        "again too, if it was open when REAPER was last closed.\n\n" ..
        "It is a line in the __startup.lua in REAPER's Scripts folder. Unticking\n" ..
        "takes the line out again and leaves the rest of the file as it was.")

    local sep = package.config:sub(1,1)
    local settingsFolder = serverScriptPath .. "settings" .. sep

    if reaper.ImGui_Button(ctx, "Export settings") then
        reaper.RecursiveCreateDirectory(settingsFolder, 0)
        local dateStr = os.date("%Y%m%d_%H%M%S")
        local filename = settingsFolder .. "articulation_server_settings_" .. dateStr .. ".json"
        local f = io.open(filename, "w")
        if f then f:write(json.encodeToJson(settings)); f:close() end
    end
    setToolTipFunc("Saves the current settings to a JSON file in the 'settings' subfolder next to the background server script.")

    reaper.ImGui_SameLine(ctx)

    if reaper.ImGui_Button(ctx, "Import settings") then
        local _, filepath = reaper.JS_Dialog_BrowseForOpenFiles(
            "Import Settings", settingsFolder, "",
            "JSON\0*.json\0All files\0*.*\0", false)
        if filepath and filepath ~= "" then
            local f = io.open(filepath, "r")
            if f then
                local content = f:read("*a"); f:close()
                local imported = json.decodeFromJson(content)
                if imported and type(imported) == "table" then
                    settings = imported
                    saveSettings()
                end
            end
        end
    end
    setToolTipFunc("Load a previously exported settings JSON file from the 'settings' subfolder.")

    reaper.ImGui_SameLine(ctx)

    if reaper.ImGui_Button(ctx, "Reset settings") then
        resetToDefaultSettings()
    end
    setToolTipFunc("Removes all stored settings and restores every option to its default value.")

end

function export.buttons_tooltip()
    if settings.show_tooltip_for_articaultion_buttons then 
        reaper.ImGui_PushFont(ctx, font, 12)
        setToolTipFunc("- Hold Super to set all selected articulations to the same\n- Hold Shift to select articulations containing name exclusively.\n- Hold Shift + Ctrl to add articulations containing name to selection")
        reaper.ImGui_PopFont(ctx)
    end
end

return export