-- @noindex
-- One articulation from another program's map, as one row of the Creator's table.
--
-- Seven formats arrive here -- Cubase's .expressionmap, Reaticulate's .reabank, and the
-- .artmap, .dpartmap, .keyswitch, .doricolib and .plist that Cakewalk, Digital
-- Performer, Studio One, Dorico and Logic save -- and they disagree about almost
-- everything: XML against JSON, note numbers against note names, colour as ARGB against
-- three floats. What they agree on is what an articulation IS: a name, a few MIDI
-- messages sent to select it, and some decoration.
--
-- So each reader's job is to say what its file means in the shape below, and this file
-- decides what a row looks like. The rules that used to sit in the expression map reader
-- -- a velocity of 127 is the default and so is not written down, an icon the guesser is
-- unsure of is worse than none -- now apply to every format, and there is one place to
-- change them.
--
-- The shape a reader hands over, all fields but title optional:
--
--   {
--     title    = "Long Sus.",        what the articulation is called
--     group    = "Long",             the group it belongs to, if the format has groups
--     color    = "#FF9999",          as articulation_colors reads one
--     delayMs  = 100,                the per-articulation delay
--     transpose = -24,
--     messages = { { status = 144, data1 = 24, data2 = 127, held = false }, ... },
--     iconHints = { "legato", "Long Leg." },   most specific first
--   }

local export = {}

export.STATUS_NOTE_ON = 144      -- 0x90
export.STATUS_NOTE_OFF = 128     -- 0x80
export.STATUS_CONTROLLER = 176   -- 0xB0
export.STATUS_PROGRAM = 192      -- 0xC0

-- The velocity this system sends when nothing says otherwise. A keyswitch at 127 is
-- saying nothing, so it is left out of the row; one at any other velocity is saying
-- something -- in the Cubase map this was first written against, the same three
-- keyswitches at different velocities are the whole difference between two slots.
export.DEFAULT_VELOCITY = 127

-- `position` is where the articulation sits in the file, counting from 1.
--
-- Every one of these formats lists its articulations in a deliberate order -- the order
-- the program shows them in -- and that order is not recoverable from the messages: in
-- half of the 269 Cubase maps measured, the keyswitch notes do not ascend with it. So it
-- is kept, as the Stream Deck index, which is the thing in this system that means
-- "where this articulation sits in a row of buttons".
function export.row(art, position, icons)
    local row = { Title = art.title }

    if art.group and art.group ~= "" then row.Group = art.group end
    if art.color and art.color ~= "" then row.Color = art.color end
    if art.delayMs and art.delayMs > 0 then row.Delay = art.delayMs end
    if art.transpose and art.transpose ~= 0 then row.Transpose = art.transpose end
    if position then row.SD = position end

    local noteCount = 0
    for _, message in ipairs(art.messages or {}) do
        local data2 = message.data2 or 0
        if message.status == export.STATUS_NOTE_ON then
            noteCount = noteCount + 1
            local key = "Note" .. noteCount
            row[key] = message.data1
            if data2 ~= export.DEFAULT_VELOCITY then row[key .. "Velocity"] = data2 end
            -- A keyswitch the program holds down for as long as the note sounds, rather
            -- than tapping once. Only some of these formats can say it.
            if message.held then row[key .. "Held"] = true end
        elseif message.status == export.STATUS_CONTROLLER then
            row["CC" .. message.data1] = data2
        elseif message.status == export.STATUS_PROGRAM then
            row.Program = message.data1
        end
    end

    if icons then
        -- The hints in order, most specific first, and the first one the guesser is sure
        -- about wins. "fx" is the guesser saying it does not know, and an icon nobody
        -- chose is worse on an import than no icon at all.
        for _, hint in ipairs(art.iconHints or {}) do
            local guess = hint and hint ~= "" and icons.guess(hint, row.Group)
            if guess and guess ~= "fx" then
                row.Icon = guess
                break
            end
        end
    end

    return row
end

-- A whole map, as the Creator holds one. `parsed` is { name, articulations }.
function export.toMap(parsed, icons)
    if not parsed then return nil end
    local tableInfo = {}
    for position, art in ipairs(parsed.articulations or {}) do
        tableInfo[#tableInfo + 1] = export.row(art, position, icons)
    end
    return {
        mapName = (parsed.name and parsed.name ~= "") and parsed.name or nil,
        tableInfo = tableInfo,
    }
end

return export
