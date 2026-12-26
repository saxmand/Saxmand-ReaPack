-- @noindex
--
-- Dynamic markings, worked out from what the MIDI actually plays.
--
-- The Dorico importer goes the other way: a score says mf and it writes CC1=64, a crescendo
-- and it ramps. This is that read backwards, for a part that was played rather than engraved
-- -- the lane holds a shape, and the question is what to write above the staff.
--
-- The numbers come from notation_dynamics: the map's own where it has any, and the standard
-- table (which is the Dorico importer's own) where it has none. So a script that has never
-- been near the Dynamics tab still gets sensible markings.
--
--------------------------------------------------------------------------------
-- What it is looking for
--------------------------------------------------------------------------------
--
-- Two things, and the difference between them is time:
--
--   A STEP. The lane moves from one level to another quickly. A score writes that as the new
--   dynamic and nothing else.
--
--   A HAIRPIN. The lane takes a while to get there. A score writes cresc. or dim. from where
--   it started, with a length, and the arriving dynamic at the end of it.
--
-- So the walk is: hold a level; when the reading leaves it, look ahead for where it settles;
-- and the time between those two is what decides which of the two was written. A reading that
-- wobbles for less than a beat is neither -- it is somebody's hand on a fader, and a marking
-- per wobble is what makes a generated part unreadable.

local export = {}

local dynamics_model = require("notation_dynamics")

--------------------------------------------------------------------------------
-- The knobs
--------------------------------------------------------------------------------

export.DEFAULTS = {
    -- Beats a level has to hold before it counts as arrived. Below this it is a wobble.
    minHold = 1.0,
    -- Beats a move has to take before it is written as a hairpin rather than a step.
    rampBeats = 1.0,
    -- Where the markings are drawn, in REAPER's own staff units. Dynamics sit below the
    -- staff, which is what a negative ypos means.
    ypos = -2,
}

local function option(opts, key)
    local value = opts and opts[key]
    if value == nil then return export.DEFAULTS[key] end
    return value
end

--------------------------------------------------------------------------------
-- The walk
--------------------------------------------------------------------------------

-- points: { { ppq = n, value = 0..127 }, ... }, in any order.
-- opts:   { ppqPerBeat = n, row = the row to read by, minHold =, rampBeats = }
--
-- Returns the markings, as:
--
--   { ppq = n, kind = "dynamic", level = "mf", token = "mf" }
--   { ppq = n, kind = "gradual", level = "crescendo", token = "crescendo",
--     lenBeats = 4, toLevel = "f" }
--
-- in time order, ready for notation_text.buildTrack.
function export.analyse(points, dynamics, opts)
    dynamics = dynamics or dynamics_model.standard()
    local ppqPerBeat = (opts and opts.ppqPerBeat) or 960
    local minHold = option(opts, "minHold") * ppqPerBeat
    local rampBeats = option(opts, "rampBeats") * ppqPerBeat

    local row = (opts and opts.row) or dynamics_model.ccRows(dynamics)[1]
        or dynamics_model.velocityRow(dynamics)
    if not row then return {} end

    -- Sorted, and levels read once: levelFor walks the row's levels and this is asked of
    -- every point of the lane.
    local sorted = {}
    for _, point in ipairs(points or {}) do
        if point.ppq and point.value then
            sorted[#sorted + 1] = { ppq = point.ppq, value = point.value }
        end
    end
    table.sort(sorted, function(a, b) return a.ppq < b.ppq end)
    if #sorted == 0 then return {} end
    for _, point in ipairs(sorted) do
        point.level = dynamics_model.levelFor(dynamics, row, point.value)
    end

    -- Where the level at `from` settles: the first point whose level then holds for minHold,
    -- or the end of the lane. Answers the index it settled at and the level it settled on.
    --
    -- How long a level held is the span of its OWN points -- the last of the run minus the
    -- first -- and not the gap to the next reading. Measuring it to the next reading makes
    -- every rung of a slow climb look like it held for however far apart the CC points
    -- happen to be, which turned one crescendo into a marking per rung.
    local function settlesAt(from)
        local i = from
        while i <= #sorted do
            local level = sorted[i].level
            local j = i
            while j < #sorted and sorted[j + 1].level == level do j = j + 1 end
            -- The last run of the lane counts as settled however short it is: there is
            -- nothing after it to move to, so it is where the part ends up.
            if sorted[j].ppq - sorted[i].ppq >= minHold or j == #sorted then
                return i, level
            end
            i = j + 1
        end
        return #sorted, sorted[#sorted].level
    end

    local out = {}
    local function say(ppq, kind, level, extra)
        local marking = { ppq = ppq, kind = kind, level = level,
                          token = dynamics_model.TOKENS[level] or level }
        for key, value in pairs(extra or {}) do marking[key] = value end
        out[#out + 1] = marking
    end

    -- The level the part starts on, written where it starts. A part with no marking at all
    -- is a part a player has to guess at.
    local startedAt, holding = settlesAt(1)
    say(sorted[1].ppq, "dynamic", holding)

    local i = startedAt
    while i <= #sorted do
        -- Walk on while the reading is still the level being held.
        local lastHeld = i
        while i <= #sorted and sorted[i].level == holding do
            lastHeld = i
            i = i + 1
        end
        if i > #sorted then break end

        -- It has left. Where does it settle, and how did it get there?
        local settled, arrived = settlesAt(i)
        local took = sorted[settled].ppq - sorted[lastHeld].ppq

        -- A hairpin is a hairpin because the lane was READ on the way: there are levels in
        -- between. A lane whose next reading is already the new level stepped, however far
        -- apart the two readings are -- the gap between them is how often the lane was
        -- written, not how long the move took.
        local throughMiddle = settled > lastHeld + 1

        if arrived == holding then
            -- A wobble that came back. Nothing is written for it; carry on from where it
            -- settled, which is the same level.
            i = settled + 1
        elseif throughMiddle and took >= rampBeats then
            -- A hairpin, from where the lane left the old level to where it reached the new
            -- one. The arriving dynamic is written at the end of it, which is how a score
            -- says what the hairpin got to.
            local direction = dynamics_model.louder(arrived, holding) and "crescendo"
                or "diminuendo"
            out[#out + 1] = {
                ppq = sorted[lastHeld].ppq,
                kind = "gradual",
                level = direction,
                token = direction,
                lenBeats = took / ppqPerBeat,
                fromLevel = holding,
                toLevel = arrived,
            }
            say(sorted[settled].ppq, "dynamic", arrived)
            holding = arrived
            i = settled + 1
        else
            -- A step. Just the new dynamic, where it arrived.
            say(sorted[settled].ppq, "dynamic", arrived)
            holding = arrived
            i = settled + 1
        end
    end

    return out
end

--------------------------------------------------------------------------------
-- Reading a take
--------------------------------------------------------------------------------

-- The points of one CC lane, on any channel.
function export.ccPoints(take, cc)
    local points = {}
    local _, _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, _, _, ppq, msg1, _, msg2, msg3 = reaper.MIDI_GetCC(take, i)
        -- The channel is in the low nibble of msg1, and a lane is a lane whichever channel
        -- it came in on -- which is what the MPE option in the editor is about.
        if ok and msg1 and msg1 >= 0xB0 and msg1 <= 0xBF and msg2 == cc then
            points[#points + 1] = { ppq = ppq, value = msg3 }
        end
    end
    return points
end

-- The notes' velocities, as points. What a part driven by velocity rather than by a lane is
-- read from.
function export.velocityPoints(take)
    local points = {}
    local _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, _, muted, ppq, _, _, _, vel = reaper.MIDI_GetNote(take, i)
        if ok and not muted then points[#points + 1] = { ppq = ppq, value = vel } end
    end
    return points
end

-- How many ppq there are to a beat in this take.
function export.ppqPerBeat(take)
    local zero = reaper.MIDI_GetPPQPosFromProjQN(take, 0)
    local one = reaper.MIDI_GetPPQPosFromProjQN(take, 1)
    local per = one - zero
    return per > 0 and per or 960
end

-- Which row of the map's dynamics a take should be read by, and its points.
--
-- The first CC row the take actually has events for, and the velocities where it has none --
-- because a part played into a CC1 lane is in the lane and a part played on the keys is in
-- the velocities, and which one it is is a fact about the take rather than a setting.
function export.sourceFor(take, dynamics)
    for _, row in ipairs(dynamics_model.ccRows(dynamics)) do
        local points = export.ccPoints(take, row.cc)
        if #points > 0 then return row, points, "CC" .. row.cc end
    end
    local velocity = dynamics_model.velocityRow(dynamics)
    if velocity then
        local points = export.velocityPoints(take)
        if #points > 0 then return velocity, points, "velocity" end
    end
    return nil, {}, nil
end

--------------------------------------------------------------------------------
-- Writing them
--------------------------------------------------------------------------------

-- The markings as the text events a take carries, as notation_convert's edits.
--
-- A gradual carries its length in beats, which is what the Dorico importer reads back off
-- one -- so a part generated here and converted back to CC1 comes out where it started.
function export.edits(markings, opts)
    local notation_text = require("notation_text")
    local ypos = option(opts, "ypos")
    local out = {}
    for _, marking in ipairs(markings or {}) do
        out[#out + 1] = {
            kind = "addText",
            ppq = marking.ppq,
            msg = notation_text.buildTrack("dynamic", marking.token, ypos, marking.lenBeats),
        }
    end
    return out
end

-- The dynamic events already in a take, so generating can replace rather than double up --
-- and so they can be taken away on their own.
--
-- A gradual is one of these too: a crescendo is `TRAC dynamic crescendo ... len 4`, so a
-- hairpin goes with the dynamics rather than surviving them.
function export.existing(take)
    local notation_text = require("notation_text")
    local out = {}
    local _, _, _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, _, _, _, kind, msg = reaper.MIDI_GetTextSysexEvt(take, i)
        if ok and kind == 15 then
            local trac = notation_text.parseTrack(msg)
            if trac and trac.kind == "dynamic" then
                out[#out + 1] = { kind = "delText", index = i }
            end
        end
    end
    return out
end

-- Just the taking away.
--
-- Whole-take rather than note by note: a dynamic is a staff event with no note attached, so
-- there is nothing for a note selection to pick out. Which takes it is about is the caller's
-- to decide, as it is for everything else on that menu.
function export.planRemove(take)
    local edits = export.existing(take)
    return edits, { removed = #edits }
end

-- Everything together: read the take, work out the markings, and answer with the edits that
-- put them there -- the old ones removed first, so running it twice gives one set.
function export.plan(take, instrumentSettings, opts)
    local dynamics = dynamics_model.of(instrumentSettings)
    local row, points, from = export.sourceFor(take, dynamics)
    if not row then
        return {}, { markings = 0, from = nil, standard = dynamics.standard }
    end

    opts = opts or {}
    local markings = export.analyse(points, dynamics, {
        ppqPerBeat = opts.ppqPerBeat or export.ppqPerBeat(take),
        row = row,
        minHold = opts.minHold,
        rampBeats = opts.rampBeats,
    })

    local edits = export.existing(take)
    for _, edit in ipairs(export.edits(markings, opts)) do edits[#edits + 1] = edit end

    local gradual = 0
    for _, marking in ipairs(markings) do
        if marking.kind == "gradual" then gradual = gradual + 1 end
    end

    return edits, { markings = #markings, gradual = gradual, from = from,
                    standard = dynamics.standard, points = #points }
end

return export
