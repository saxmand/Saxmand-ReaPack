-- @noindex
--
-- Dynamic markings, played: what the score says, written into the lanes the library hears.
--
-- dynamics_from_midi next door reads a lane and works out what to write above the staff.
-- This is the same thing the other way round, for a part that was engraved rather than
-- played -- a MusicXML import, or a take somebody marked up by hand. The score says mf and
-- the lane is set; it says crescendo and the lane ramps.
--
-- It is the Dorico importer's own conversion (Jesper/Dorico/convert_dynamics_to_cc1.lua)
-- moved here and put on the map's numbers. That one writes CC1 off a table of its own. This
-- one writes whichever CCs the script's Dynamics tab says the library listens to, by the
-- numbers set there -- and CC1 by the standard table, which is that importer's own, where
-- the script says nothing.
--
--------------------------------------------------------------------------------
-- What a score says, and what a lane does about it
--------------------------------------------------------------------------------
--
--   A LEVEL. `TRAC dynamic mf`. The lane goes to mf's number and stays there.
--
--   A HAIRPIN. `TRAC dynamic crescendo len 4`, or `cresc.` written as staff text with no
--   length at all. The lane ramps from the level standing where the hairpin starts to the
--   level it arrives at -- and what it arrives at is the part a score leaves to the reader:
--
--     * a level written at its end, or within half a beat after it: that level;
--     * nothing written there: one level on from where it started;
--     * and a hairpin that would arrive where it started -- mf, cresc., mf -- starts a
--       level back instead, because a crescendo that does not move is not what was meant.
--
-- A hairpin is laid through the levels between its two ends, each given the same share of
-- its length, so a crescendo from p to f passes mp a third of the way along. For one lane
-- that is near enough a straight line. It matters for a second lane that only opens up at
-- the loud end, which has to sit still until the hairpin gets that far.
--
-- A change of level with no hairpin is eased in over the half beat before it rather than
-- jumped to, since a lane that jumps under a held note is heard as a bump. And the first
-- level is set a beat ahead of where it is written, for an instrument that plays ahead of
-- the beat and would otherwise sound its first note on whatever the lane held before.
--
-- Note velocities are not touched. A lane is something this can own outright; the notes'
-- velocities may be somebody's playing.

local export = {}

local dynamics_model = require("notation_dynamics")

--------------------------------------------------------------------------------
-- The knobs
--------------------------------------------------------------------------------

export.DEFAULTS = {
    -- Levels a hairpin moves by where the score does not say what it arrives at.
    stepBy = 1,
    -- Beats after a hairpin's end within which a written level is what it arrives at.
    arriveBeats = 0.5,
    -- Beats a change of level with no hairpin is eased in over. 0 is a jump.
    easeBeats = 0.5,
    -- Beats ahead of the first marking that the lane is set.
    leadBeats = 1.0,
    -- Where a hairpin starts when nothing says: no level standing and none written after.
    startLevel = "mp",
}

local function option(opts, key)
    local value = opts and opts[key]
    if value == nil then return export.DEFAULTS[key] end
    return value
end

local function round(number)
    return math.floor(number + 0.5)
end

--------------------------------------------------------------------------------
-- The words
--------------------------------------------------------------------------------

-- Every way a score spells the two directions. REAPER's own hairpins and a MusicXML wedge
-- both say crescendo and diminuendo in full; the short forms are what arrives as text.
local GRADUAL = {
    crescendo = "crescendo", ["cresc."] = "crescendo", cresc = "crescendo",
    diminuendo = "diminuendo", ["dim."] = "diminuendo", dim = "diminuendo",
    decrescendo = "diminuendo", ["decresc."] = "diminuendo", decresc = "diminuendo",
}

-- What a word out of a score is: "level" and which, "gradual" and which way, or nothing.
--
-- Nothing is the honest answer for sfz, fp and the rest of the accents. They are not a
-- level the part then stays at, and playing one as if it were would move every note after
-- it -- so they are left for the caller to name rather than guessed at.
function export.classify(token)
    token = tostring(token or ""):lower()
    if dynamics_model.isLevel(token) then return "level", token end
    if GRADUAL[token] then return "gradual", GRADUAL[token] end
    -- More p's than the table has is still the quietest there is, and the same at the top.
    if token:match("^pppp+$") then return "level", "ppp" end
    if token:match("^ffff+$") then return "level", "fff" end
    return nil
end

--------------------------------------------------------------------------------
-- The levels an instrument has
--------------------------------------------------------------------------------

-- A level the score wrote, as the nearest one the instrument has. A library sampled in
-- three layers plays a pp as its quietest, and the walk below only ever deals in levels
-- that exist. Where two are equally near, the louder: enabled() is loudest first and only
-- a strictly nearer one replaces what was found.
function export.snap(dynamics, level)
    local at = dynamics_model.indexOf(level)
    if not at then return nil end
    local best, bestGap
    for _, enabled in ipairs(dynamics_model.enabled(dynamics)) do
        local gap = math.abs(dynamics_model.indexOf(enabled) - at)
        if bestGap == nil or gap < bestGap then best, bestGap = enabled, gap end
    end
    return best
end

-- A level some steps along a hairpin's way: `by` levels on in the direction it moves, or
-- back against it where `by` is negative. Counted in the levels the instrument has, and
-- stopped at the ends.
function export.step(dynamics, level, gradual, by)
    local enabled = dynamics_model.enabled(dynamics)
    local from = export.snap(dynamics, level)
    local at
    for i, one in ipairs(enabled) do
        if one == from then at = i end
    end
    if not at then return level end
    -- Louder is UP the list, so a crescendo moving on is an index going down.
    local to = at + (gradual == "crescendo" and -(by or 0) or (by or 0))
    if to < 1 then to = 1 end
    if to > #enabled then to = #enabled end
    return enabled[to]
end

-- Whether moving from one level to another is moving the way the hairpin says.
function export.onTheWay(from, to, gradual)
    if gradual == "crescendo" then return dynamics_model.louder(to, from) end
    return dynamics_model.louder(from, to)
end

-- The levels strictly between two, in the order a move from the first to the second passes
-- them.
function export.between(dynamics, from, to)
    local a, b = dynamics_model.indexOf(from), dynamics_model.indexOf(to)
    local out = {}
    if not a or not b or a == b then return out end
    local low, high = math.min(a, b), math.max(a, b)
    for _, level in ipairs(dynamics_model.enabled(dynamics)) do
        local at = dynamics_model.indexOf(level)
        if at > low and at < high then out[#out + 1] = level end
    end
    -- enabled() is loudest first, which is the order a diminuendo passes them in. A move
    -- getting louder passes them the other way.
    if a > b then
        local reversed = {}
        for i = #out, 1, -1 do reversed[#reversed + 1] = out[i] end
        out = reversed
    end
    return out
end

-- A row's number for a level -- or, where the row says nothing about that level, for the
-- nearest level it does speak about.
--
-- A CC11 that only opens from f upwards says nothing about mp. It is not nothing AT mp,
-- though: it is sitting at the bottom of its span, and a lane left where the last loud
-- passage put it would have the quiet one played with the lid still off.
function export.valueNear(dynamics, row, level)
    local at = dynamics_model.indexOf(level)
    if not at then return nil end
    -- Nearest first, and a level the row does cover is nearest to itself -- so this is the
    -- row's own number wherever it has one, with no separate asking.
    local best, bestGap
    for _, covered in ipairs(dynamics_model.levelsOf(dynamics, row)) do
        local number = dynamics_model.valueFor(dynamics, row, covered)
        if number then
            local gap = math.abs(dynamics_model.indexOf(covered) - at)
            if bestGap == nil or gap < bestGap then best, bestGap = number, gap end
        end
    end
    return best
end

--------------------------------------------------------------------------------
-- The walk
--------------------------------------------------------------------------------

-- markings: { { ppq = n, level = "mf" } | { ppq = n, gradual = "crescendo", endPpq = n } }
-- opts:     { ppqPerBeat = n, endPpq = where the part ends, and any of the knobs }
--
-- Returns what the lanes should do, in levels rather than numbers so that every row can be
-- written off the one reading, in time order:
--
--   { ppq = n, level = "mf" }                     go to mf here and hold
--   { ppq = n, level = "mf", ramp = "hairpin" }   move to the next point through the
--                                                 levels between
--   { ppq = n, level = "mf", ramp = "ease" }      move to the next point straight
--
-- and a count: { hairpins = n, stranded = n }. A stranded hairpin is one with no length and
-- nothing after it to run to, which has nowhere to go and is left out.
function export.shape(markings, dynamics, opts)
    dynamics = dynamics or dynamics_model.standard()
    local ppqPerBeat = (opts and opts.ppqPerBeat) or 960
    local arrive = option(opts, "arriveBeats") * ppqPerBeat
    local stepBy = option(opts, "stepBy")

    -- In time order. At one position a level comes before a hairpin, so a hairpin written
    -- with a level under it starts from that level; otherwise as the take had them.
    local sorted = {}
    for i, marking in ipairs(markings or {}) do
        local level = marking.level and export.snap(dynamics, marking.level)
        if marking.ppq and (level or marking.gradual) then
            sorted[#sorted + 1] = { ppq = marking.ppq, level = level,
                                    gradual = marking.gradual, endPpq = marking.endPpq,
                                    order = marking.order or i }
        end
    end
    table.sort(sorted, function(a, b)
        if a.ppq ~= b.ppq then return a.ppq < b.ppq end
        if (a.gradual ~= nil) ~= (b.gradual ~= nil) then return b.gradual ~= nil end
        return a.order < b.order
    end)

    -- One point to a position. A later word about the same place replaces an earlier one,
    -- which is what lets a hairpin take over the level written under its start.
    local at = {}
    local function put(ppq, level, ramp)
        at[ppq] = { ppq = ppq, level = level, ramp = ramp }
    end

    local standing, open = nil, nil
    local count = { hairpins = 0, stranded = 0 }

    -- A hairpin is written out when what it arrives at is known, which is not until the
    -- marking after it has been seen. `arrival` is the level a score wrote for it, or nil
    -- where it wrote none.
    local function close(hairpin, atPpq, arrival)
        if not atPpq or atPpq <= hairpin.ppq then
            count.stranded = count.stranded + 1
            return
        end
        local from, to = hairpin.from, arrival
        if arrival then
            -- Arriving where it started, or on the wrong side of it, it starts a step
            -- before the arrival instead: the written level is where the score says the
            -- hairpin gets to, and the direction is which way it was going when it did.
            if from == nil or not export.onTheWay(from, arrival, hairpin.gradual) then
                from = export.step(dynamics, arrival, hairpin.gradual, -stepBy)
            end
        else
            from = from or export.snap(dynamics, option(opts, "startLevel"))
            to = export.step(dynamics, from, hairpin.gradual, stepBy)
        end
        put(hairpin.ppq, from, from ~= to and "hairpin" or nil)
        -- A written arrival puts its own point, as any level does.
        if not arrival then put(atPpq, to) end
        count.hairpins = count.hairpins + 1
        standing = to
    end

    for _, marking in ipairs(sorted) do
        if marking.gradual then
            if open then
                -- A second hairpin while one is open. The open one ends where it said it
                -- would, or here if it never said or said later than this.
                close(open, open.endPpq and math.min(open.endPpq, marking.ppq) or marking.ppq)
            end
            open = { ppq = marking.ppq, gradual = marking.gradual, endPpq = marking.endPpq,
                     from = standing }
        else
            if open then
                if open.endPpq == nil or marking.ppq - open.endPpq <= arrive then
                    close(open, marking.ppq, marking.level)
                else
                    close(open, open.endPpq)
                end
                open = nil
            end
            put(marking.ppq, marking.level)
            standing = marking.level
        end
    end
    -- The last one has nothing after it to arrive at: its own end, or the end of the part
    -- where it has no end of its own.
    if open then close(open, open.endPpq or (opts and opts.endPpq)) end

    local points = {}
    for _, point in pairs(at) do points[#points + 1] = point end
    table.sort(points, function(a, b) return a.ppq < b.ppq end)

    -- Easing. Where the level changes and nothing is already ramping towards the change,
    -- the old level is held until half a beat before and moved from there. A change closer
    -- to the point before it than that is ramped the whole way instead.
    local ease = round(option(opts, "easeBeats") * ppqPerBeat)
    if ease > 0 then
        local eased = {}
        for i, point in ipairs(points) do
            local before = points[i - 1]
            if before and not before.ramp and before.level ~= point.level then
                if point.ppq - ease > before.ppq then
                    eased[#eased + 1] = { ppq = point.ppq - ease, level = before.level,
                                          ramp = "ease" }
                else
                    before.ramp = "ease"
                end
            end
            eased[#eased + 1] = point
        end
        points = eased
    end

    -- The lead-in: the first level, set ahead of where it is written. Not before the start
    -- of the take, where there is nothing to play it.
    local lead = round(option(opts, "leadBeats") * ppqPerBeat)
    local first = points[1]
    if first and lead > 0 then
        local leadAt = math.max(0, first.ppq - lead)
        if leadAt < first.ppq then
            table.insert(points, 1, { ppq = leadAt, level = first.level })
        end
    end

    return points, count
end

-- What one row's lane holds for that: { { ppq = n, value = 0..127, shape = 0 | 1 } }.
--
-- Shape 1 is REAPER's linear -- the point ramps to the one after it -- and 0 is square.
--
-- A hairpin gets a point for each level it passes on the way, each the same share of its
-- length along. Those are then taken back out wherever they sit exactly on the line between
-- their neighbours, which is every one of them for a row that is not moving at all: a lane
-- full of points that say nothing is a lane nobody can edit.
function export.pointsFor(points, dynamics, row)
    local out = {}
    for i, point in ipairs(points or {}) do
        local value = export.valueNear(dynamics, row, point.level)
        if value then
            out[#out + 1] = { ppq = point.ppq, value = value, shape = point.ramp and 1 or 0 }
            local after = points[i + 1]
            if point.ramp == "hairpin" and after then
                local passed = export.between(dynamics, point.level, after.level)
                for n, level in ipairs(passed) do
                    local share = n / (#passed + 1)
                    out[#out + 1] = {
                        ppq = round(point.ppq + (after.ppq - point.ppq) * share),
                        value = export.valueNear(dynamics, row, level),
                        shape = 1, passing = true,
                    }
                end
            end
        end
    end

    local kept = {}
    for i, point in ipairs(out) do
        local before, after = out[i - 1], out[i + 1]
        local onTheLine = point.passing and before and after
            and (point.value - before.value) * (after.ppq - point.ppq)
                == (after.value - point.value) * (point.ppq - before.ppq)
        if not onTheLine then
            kept[#kept + 1] = { ppq = point.ppq, value = point.value, shape = point.shape }
        end
    end
    return kept
end

--------------------------------------------------------------------------------
-- Reading a take
--------------------------------------------------------------------------------

-- The dynamic markings in a take, and the words that were not understood.
--
-- A dynamic event, or cresc. / dim. written as staff text -- which is how a score says a
-- hairpin it does not draw, and how the MusicXML importer brings one in. Any other staff
-- text is a playing technique and is the notation grid's business, not this one's.
function export.read(take, ppqPerBeat)
    local notation_text = require("notation_text")
    ppqPerBeat = ppqPerBeat or 960
    local markings, unread, seen = {}, {}, {}
    local _, _, _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, _, _, ppq, kind, msg = reaper.MIDI_GetTextSysexEvt(take, i)
        if ok and kind == 15 then
            local trac = notation_text.parseTrack(msg)
            local what, value
            if trac and trac.kind == "dynamic" then
                what, value = export.classify(trac.value)
                if not what and trac.value and not seen[trac.value] then
                    seen[trac.value] = true
                    unread[#unread + 1] = trac.value
                end
            elseif trac and trac.kind == "text" then
                what, value = export.classify(trac.value)
                if what ~= "gradual" then what = nil end
            end
            if what == "level" then
                markings[#markings + 1] = { ppq = round(ppq), level = value, order = i }
            elseif what == "gradual" then
                -- The length is in beats, which is what dynamics_from_midi writes and what
                -- a MusicXML wedge comes in as. No length, or none to speak of, is a
                -- hairpin that runs until something else is said.
                local len = tonumber(trac.len)
                markings[#markings + 1] = {
                    ppq = round(ppq), gradual = value, order = i,
                    endPpq = (len and len > 0) and round(ppq + len * ppqPerBeat) or nil,
                }
            end
        end
    end
    return markings, unread
end

-- The points a lane already holds, as the edits that take them out. On any channel: a lane
-- is a lane whichever channel it came in on, which is how dynamics_from_midi reads one.
function export.existing(take, cc)
    local out = {}
    local _, _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, _, _, _, msg1, _, msg2 = reaper.MIDI_GetCC(take, i)
        if ok and msg1 and msg1 >= 0xB0 and msg1 <= 0xBF and msg2 == cc then
            out[#out + 1] = { kind = "delCC", index = i }
        end
    end
    return out
end

-- The channel to write on: the one most of the notes are on, and the lowest of those where
-- it is a tie. Channel 0 for a take with no notes at all.
function export.channelFor(take)
    local counts, best, bestCount = {}, 0, 0
    local _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, _, _, _, _, chan = reaper.MIDI_GetNote(take, i)
        if ok and chan then
            counts[chan] = (counts[chan] or 0) + 1
            if counts[chan] > bestCount or (counts[chan] == bestCount and chan < best) then
                best, bestCount = chan, counts[chan]
            end
        end
    end
    return best
end

-- Where the part ends: the end of its last note, or nil for a take with none. What a
-- hairpin with no length and nothing after it runs to.
function export.partEnd(take)
    local last
    local _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, _, _, _, endPpq = reaper.MIDI_GetNote(take, i)
        if ok and endPpq and (last == nil or endPpq > last) then last = endPpq end
    end
    return last
end

-- The rows to write: every CC row the map's dynamics have, and CC1 by the standard numbers
-- where they have none -- a map that has set nothing, or one that has only ever said what
-- its velocities mean.
function export.rowsFor(dynamics)
    local rows = dynamics_model.ccRows(dynamics)
    if #rows > 0 then return rows end
    return { dynamics_model.ccRows(dynamics_model.standard())[1] }
end

--------------------------------------------------------------------------------
-- Everything together
--------------------------------------------------------------------------------

-- Read the take's markings, work out what the lanes should do, and answer with the edits
-- that make them do it -- each lane's old points removed first, so running it twice gives
-- one set and a lane left over from before the score changed does not fight the new one.
--
-- The whole take, whatever is selected: a dynamic sits on the staff and has no note to be
-- selected with, which is the rule the other two dynamics entries go by as well.
function export.plan(take, instrumentSettings, opts)
    opts = opts or {}
    local dynamics = dynamics_model.of(instrumentSettings)
    local rows = export.rowsFor(dynamics)
    -- A map with dynamics of its own and no CC among them -- velocities only -- is written
    -- to CC1 by the standard numbers, the same as a map that sets nothing. It is not the
    -- same thing to be told, though: that map did set its dynamics, and what it wants to
    -- hear is why a lane it never named has points in it. (The standard dynamics have
    -- their CC1 row, so a map that sets nothing is never this case.)
    local fellBack = #dynamics_model.ccRows(dynamics) == 0

    local labels = {}
    for _, row in ipairs(rows) do labels[#labels + 1] = dynamics_model.rowLabel(row) end

    local ppqPerBeat = opts.ppqPerBeat
    if not ppqPerBeat then
        ppqPerBeat = require("dynamics_from_midi").ppqPerBeat(take)
    end

    local markings, unread = export.read(take, ppqPerBeat)
    local report = { markings = #markings, gradual = 0, points = 0, replaced = 0,
                     stranded = 0, to = table.concat(labels, " and "), unread = unread,
                     standard = dynamics.standard, fallback = fellBack or nil }

    local points, count = export.shape(markings, dynamics, {
        ppqPerBeat = ppqPerBeat,
        endPpq = opts.endPpq or export.partEnd(take),
        stepBy = opts.stepBy, arriveBeats = opts.arriveBeats,
        easeBeats = opts.easeBeats, leadBeats = opts.leadBeats,
        startLevel = opts.startLevel,
    })
    report.gradual = count.hairpins
    report.stranded = count.stranded

    local chan = export.channelFor(take)
    local edits = {}
    for _, row in ipairs(rows) do
        local lane = export.pointsFor(points, dynamics, row)
        -- A lane's old points go only where there are new ones to put in their place. A
        -- take with no markings, a hairpin with nowhere to run, a row with no numbers:
        -- each writes nothing -- and nothing written is the lane left as it was, not the
        -- lane emptied.
        if #lane > 0 then
            for _, edit in ipairs(export.existing(take, row.cc)) do
                edits[#edits + 1] = edit
                report.replaced = report.replaced + 1
            end
            for _, point in ipairs(lane) do
                edits[#edits + 1] = { kind = "addCC", ppq = point.ppq, chan = chan,
                                      cc = row.cc, value = point.value, shape = point.shape }
                report.points = report.points + 1
            end
        end
    end

    return edits, report
end

return export
