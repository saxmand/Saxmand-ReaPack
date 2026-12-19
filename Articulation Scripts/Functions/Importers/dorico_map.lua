-- @noindex
-- Reading a Dorico expression map, .doricolib.
--
-- The richest of the seven, and the only one with a delay and a transpose. It is also
-- the only one whose entries are not one-to-one with articulations: Dorico lists playing
-- technique COMBINATIONS, so the same instrument gets "Natural [Long]", which applies
-- when the written note is long, and "Long [Forced]", which applies when the player asks
-- for it by name. Both send the same keyswitch. They are kept as separate rows because
-- that is what the file says, and because the names are the useful part -- the condition
-- they differ by has nowhere to live here.
--
--   kScoreLibrary  or  kScoreLibraryAndOptions wrapping one
--     ExpressionMapDefinition
--       name, creator, description, pluginNames
--       playingTechniqueCombination
--         name                       what the technique is called
--         techniqueIDs               "pt.legato", Steinberg's own vocabulary
--         conditionString            "NoteLength > kShort"; nothing here reads it
--         millisecondsBefore         the delay
--         transpose
--         switchOnActions            what is sent to choose it

local export = {}

local xml = require("xml_text")
local rows = require("articulation_rows")
local values = require("map_values")
-- Dorico and Cubase are the same company and share one vocabulary of playing techniques.
local playing_techniques = require("playing_techniques")

export.ext = "doricolib"
export.label = "Dorico expression map"
export.program = "Dorico"
export.order = 70

-- A Dorico switch action, as a MIDI message. Answers nothing for the kinds that are not
-- messages at all.
local function messageFor(action)
    local kind = xml.textIn(action, "type")
    local param1 = xml.numberIn(action, "param1")
    local param2 = xml.numberIn(action, "param2")

    -- kNoteVelocity sends the same thing as kKeySwitch, whatever the name suggests. It
    -- looked at first like a velocity range -- "this technique is what you get when you
    -- play this hard" -- and the 647 techniques that use it were being imported with no
    -- keyswitch at all. Checking param1 against the note Cakewalk sends for the same
    -- articulation of the same instrument settled it: 286 of 286 agree, none differ. So
    -- param1 is a note number here too, and param2, always 127, is its velocity.
    if kind == "kKeySwitch" or kind == "kNoteVelocity" then
        return { status = rows.STATUS_NOTE_ON, data1 = param1,
                 data2 = param2 or rows.DEFAULT_VELOCITY }
    elseif kind == "kControlChange" then
        return { status = rows.STATUS_CONTROLLER, data1 = param1, data2 = param2 or 0 }
    elseif kind == "kProgramChange" then
        return { status = rows.STATUS_PROGRAM, data1 = param1, data2 = 0 }
    end
    -- Anything else -- Dorico has actions for things this system has no notion of -- is
    -- not a message, so there is nothing to send.
    return nil
end

function export.read(text)
    local document = xml.parse(text)
    -- Dorico saves a library two ways. A plain one is a kScoreLibrary. The fuller kind,
    -- which Art Conductor names "... PBT", wraps that in a kScoreLibraryAndOptions and
    -- adds the custom playing techniques the map refers to -- 26 of the 93 measured. The
    -- expression map inside is the same either way, so both are read.
    local library = xml.childOf(document, "kScoreLibrary")
        or xml.childOf(document, "kScoreLibraryAndOptions")
    if not library then
        return nil, "This is not a Dorico library: no kScoreLibrary in it."
    end
    local definitions = xml.descendantsOf(library, "ExpressionMapDefinition")
    if #definitions == 0 then
        return nil, "This Dorico library holds no expression maps."
    end
    local definition = definitions[1]

    local combinations = xml.descendantsOf(definition, "playingTechniqueCombination")
    if #combinations == 0 then
        return nil, "This Dorico expression map has no playing techniques in it."
    end

    local articulations = {}
    for _, combination in ipairs(combinations) do
        local title = xml.textIn(combination, "name", "")
        local messages = {}
        local switchOn = xml.childOf(combination, "switchOnActions")
        for _, action in ipairs(xml.childrenOf(switchOn, "switchOnAction")) do
            local message = messageFor(action)
            if message and message.data1 then messages[#messages + 1] = message end
        end

        -- The name is asked before the playing technique, which is the other way round
        -- from the Cubase reader, and measured rather than guessed. Cubase slot names are
        -- abbreviations -- "Long Leg." -- so there the technique is the clearer of the
        -- two. Dorico's names are Art Conductor's own and say the technique in full, with
        -- the notation technique as a bracketed condition: 95 slots named
        -- "Natural [Staccato]" and the like carry the id pt.natural, and asking the id
        -- first drew every one of them as a plain long note. Worse, "Legato + NV" is
        -- pt.legato+pt.nonVibrato, which the guesser read as legato-vibrato -- the
        -- opposite of what it is.
        --
        -- Of the 129 techniques where the two hints disagree the name is right in all
        -- 129, and the id never finds an icon the name misses. It stays as the fallback
        -- for a map whose names say less than these do.
        local techniques = xml.textIn(combination, "techniqueIDs")
        articulations[#articulations + 1] = {
            title = title,
            delayMs = xml.numberIn(combination, "millisecondsBefore"),
            transpose = xml.numberIn(combination, "transpose"),
            messages = messages,
            iconHints = values.hints(title, playing_techniques.words(techniques)),
        }
    end

    return {
        name = xml.textIn(definition, "name"),
        articulations = articulations,
        otherMapCount = #definitions - 1,
    }
end

function export.toMap(parsed, icons)
    return rows.toMap(parsed, icons)
end

return export
