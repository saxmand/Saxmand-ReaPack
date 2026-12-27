-- @noindex
--
-- Converting a take between score notation and this package's articulation text.
--
-- The two are different kinds of statement and the conversion is lossy both ways. What each
-- one can say, and the ten situations a reader meets, are written down in
-- dev/notes/articulation-text.md; this is the conversion itself.
--
--   Articulation text -> notation   A note's name says what every shown layer is on. The
--                                   grid is read backwards to find which markings would ask
--                                   for that, and those are written. A layer the Default row
--                                   already covers needs no marking at all, so the usual
--                                   answer is one or two marks and not a mark per layer.
--
--   Notation -> articulation text   The markings on the note, plus whatever staff state is
--                                   standing, are resolved through the grid exactly as the
--                                   generated script resolves them, and the name that comes
--                                   out is written as the note's text.
--
--   Strip                           The text goes and nothing else does. For a take that has
--                                   been converted to notation and is going out to a score.
--
-- Nothing here writes a MIDI event. Each of the three answers with a list of edits, and the
-- caller commits them -- which is what lets one conversion be one undo point, lets the menu
-- say what it is about to do, and lets the whole of it be tested without REAPER.

local export = {}

local musicxml = require("musicxml")
local notation_grid = require("notation_grid")
local notation_text = require("notation_text")
local dynamic_layers = require("dynamic_layers")

-- The text lane's mirror, so a converted take's lane agrees with its notation. Required
-- rather than taken off the global the server sets, so this module stands on its own -- and
-- called through pcall, because the mirror reads `settings` and a conversion is not worth
-- failing over a lane that is only there to be looked at.
local mirror = require("mirror_notation_to_unique_text_events")

--------------------------------------------------------------------------------
-- Names and parts
--------------------------------------------------------------------------------

export.SEPARATOR = " / "

-- A name into its parts. The same split the script does, and the same one
-- change_articulation.split_exact does: on the separator exactly, so a name with a bare
-- slash in it survives.
function export.partsOf(name)
    local parts = {}
    name = tostring(name or "")
    local at = 1
    while true do
        local from, to = name:find(export.SEPARATOR, at, true)
        if not from then break end
        parts[#parts + 1] = name:sub(at, from - 1)
        at = to + 1
    end
    parts[#parts + 1] = name:sub(at)
    return parts
end

-- Parts back into a name. Trailing empties go, the ones in the middle stay -- see rule 2 and
-- rule 3 in the note. This is change_articulation.joinParts, stated here because this module
-- is asked the question without a track in front of it.
function export.joinParts(parts)
    local last = 0
    for i, part in ipairs(parts or {}) do
        if part ~= "" then last = i end
    end
    return table.concat(parts or {}, export.SEPARATOR, 1, last)
end

-- Where an articulation NAME sits in a layer, and what its title is.
--
-- The name in a note's text is the entry's `articulation` -- "Group: Title" on a map that
-- uses groups -- and the grid's cells hold the Title. Going from one to the other is this,
-- and it is why a converter cannot work off the grid alone.
local function findInLayer(layers, layerNumber, name)
    for _, layer in ipairs(layers or {}) do
        if layer.number == layerNumber then
            for place, art in ipairs(layer.articulations or {}) do
                if not art.live and art.articulation == name then
                    return place, art.title or art.articulation
                end
            end
        end
    end
    return nil
end

-- What a layer's place is called in a note's text.
local function nameOfPlace(layers, layerNumber, place)
    for _, layer in ipairs(layers or {}) do
        if layer.number == layerNumber then
            local art = (layer.articulations or {})[place]
            if art and not art.live then return art.articulation end
        end
    end
    return nil
end

--------------------------------------------------------------------------------
-- A note's text -> which layer is on which articulation
--------------------------------------------------------------------------------

-- Returns { [layer] = title }, and the parts nothing could be made of.
--
-- Two passes, because a name does not say which layers were on show when it was written
-- (situation 4 in the note):
--
--   Positional first -- part one is layer one -- which is right whenever nothing was hidden,
--   and is the only reading that can tell two layers holding the same name apart.
--
--   By name second, for the parts the positional reading could not place. A part is looked
--   for in every layer that has not already been spoken for, nearest first.
--
-- A part that is empty is a layer that was on show with nothing chosen in it. It places a
-- layer -- which is what keeps the parts after it lined up -- and says nothing about it.
function export.wantedFrom(name, layers)
    local parts = export.partsOf(name)
    local wanted, unplaced = {}, {}

    local positional = true
    for i, part in ipairs(parts) do
        local layer = layers and layers[i]
        if part == "" then
            -- An empty part takes its layer's place and says nothing about it, which is what
            -- keeps the parts after it lined up. There is nothing to record for it: the
            -- layer it placed is the one at its own index, and the index is the reading.
        elseif layer then
            local place, title = findInLayer(layers, layer.number, part)
            if place then
                wanted[layer.number] = title
            else
                positional = false
            end
        else
            positional = false
        end
    end
    if positional then return wanted, unplaced end

    -- The positional reading did not hold. Start again and place what can be placed.
    local taken = {}
    wanted = {}
    for _, part in ipairs(parts) do
        if part ~= "" then
            local placed = false
            for _, layer in ipairs(layers or {}) do
                if not taken[layer.number] then
                    local place, title = findInLayer(layers, layer.number, part)
                    if place then
                        wanted[layer.number] = title
                        taken[layer.number] = true
                        placed = true
                        break
                    end
                end
            end
            if not placed then unplaced[#unplaced + 1] = part end
        end
    end
    return wanted, unplaced
end

--------------------------------------------------------------------------------
-- Which markings would ask for that
--------------------------------------------------------------------------------
--
-- The grid read backwards. A marking is a candidate where it names one of the titles the
-- note wants, in the layer that wants it; it is rejected where it ALSO names a different
-- title in a layer the note wants, because writing it would change that layer as well.
--
-- Then greedily: the candidate covering the most still-uncovered layers wins, ties going to
-- the one nearer the top of the grid, and a candidate is only taken where REAPER has
-- somewhere to put it and where it fits beside what has already been taken -- one
-- `articulation`, one `ornament`, one slur, one staff state, and nothing from a group
-- already spoken for.
--
-- Greedy rather than exhaustive on purpose. The exhaustive answer needs every subset of up
-- to 52 markings, this runs per note, and the cases where greedy is not also optimal are
-- cases where the map has said two things that cannot both be written anyway -- which is
-- reported either way.

-- The keys a note takes only ONE of.
--
-- Not `articulation` and not `ornament`: a note marked staccato and accent arrives as
-- `articulation staccato articulation accent`, which is what the MusicXML importer in
-- Jesper/Dorico writes, so repeats are what a score really looks like and two markings of
-- different groups both go on. What is single is a phrase -- one slur over a note -- and the
-- staff state, of which the generated script carries exactly one.
--
-- Two markings about the same thing are kept apart by the registry's own groups instead, so
-- a note is still never both staccato and tenuto.
local SINGLE = { phrase = true, track = true }

function export.plan(notation, wanted, layers)
    local covered, need = {}, {}

    -- The Default row is the floor, and a marking of its own beats it. A layer the default
    -- already puts where the note wants is covered either way, so nothing is ever reported
    -- missing for it -- but it is still asked for, so a marking that says the same thing is
    -- picked and written. That is the useful direction: in CSS NEW 3.2 legato is the default
    -- AND it is a slur, and a part whose legato passages carry no slur is not a part.
    local byDefault = {}
    for layer, title in pairs(wanted or {}) do
        if notation_grid.chosen(notation, notation_grid.DEFAULT, layer) == title then
            byDefault[layer] = true
        end
        need[layer] = title
    end

    local picked, slots = {}, {}
    local unwritable = {}

    local function rowsInOrder()
        local out = {}
        for _, row in ipairs(notation_grid.rows()) do
            if not row.heading and not row.default then out[#out + 1] = row.name end
        end
        return out
    end
    local order = rowsInOrder()

    while true do
        local best, bestScore
        for _, marking in ipairs(order) do
            if not picked[marking] then
                local row = notation_grid.rowOf(notation, marking)
                local score, contradicts = 0, false
                for layer, title in pairs(row) do
                    if (wanted or {})[layer] == nil then
                        -- Says something about a layer the note has no opinion on. Allowed:
                        -- a hidden layer, or one the text did not reach.
                    elseif wanted[layer] ~= title then
                        contradicts = true
                        break
                    elseif need[layer] then
                        score = score + 1
                    end
                end

                if not contradicts and score > 0 then
                    local key = notation_text.keyFor(marking)
                    if not key then
                        -- The grid can hold it and REAPER has no word for it, so it cannot be
                        -- written. Said rather than dropped: this is the commonest reason a
                        -- conversion looks like it did nothing.
                        unwritable[marking] = true
                    elseif SINGLE[key] and slots[key] then
                        -- Nowhere left to put it: one slur, one staff state.
                    else
                        -- Two markings about the same thing cannot be on one note -- a
                        -- note is not both staccato and tenuto -- and the registry is what
                        -- says so, rather than a second rule here.
                        local fits = true
                        for already in pairs(picked) do
                            if not musicxml.combines(marking, already) then fits = false end
                        end
                        -- Strictly greater, so a tie goes to the row nearer the top: `order`
                        -- is walked downwards and a later candidate has to beat it outright.
                        if fits and (bestScore == nil or score > bestScore) then
                            best, bestScore = marking, score
                        end
                    end
                end
            end
        end

        if not best then break end

        picked[best] = true
        slots[notation_text.keyFor(best)] = best
        for layer, title in pairs(notation_grid.rowOf(notation, best)) do
            if need[layer] == title then
                need[layer] = nil
                covered[layer] = best
            end
        end
    end

    -- In grid order, so two notes that want the same thing get the same answer.
    local markings = {}
    for _, marking in ipairs(order) do
        if picked[marking] then markings[#markings + 1] = marking end
    end

    -- What is left wanting. A layer the Default row already answers is not wanting, however
    -- little the markings said about it -- asking for it was only ever a way of letting a
    -- marking take it.
    local uncovered = {}
    for layer, title in pairs(need) do
        if byDefault[layer] then
            covered[layer] = notation_grid.DEFAULT
        else
            uncovered[#uncovered + 1] = { layer = layer, title = title }
        end
    end
    table.sort(uncovered, function(a, b) return a.layer < b.layer end)

    local noWord = {}
    for marking in pairs(unwritable) do noWord[#noWord + 1] = marking end
    table.sort(noWord)

    return markings, uncovered, noWord, covered
end

--------------------------------------------------------------------------------
-- Markings -> the note's text
--------------------------------------------------------------------------------

-- The name a note should carry, given what the markings resolved to.
--
-- `selected` is layer -> place, as notation_grid.resolve answers it. A layer no marking and
-- no Default row names keeps whatever `standing` says, which is the sliders as they are --
-- the grid is additive, so a marking saying nothing about a layer leaves it where it was.
--
-- Visibility is worked out from the MERGED selection rather than from the sliders, because
-- a marking that moves layer one can open or close the layers after it, and a name built
-- against the old visibility would name the wrong layers.
function export.nameFor(layers, selected, standing, layerInfo)
    local merged = {}
    for _, layer in ipairs(layers or {}) do
        merged[layer.number] = (selected or {})[layer.number]
            or (standing or {})[layer.number]
    end

    local shown = dynamic_layers.visible(layers, merged, layerInfo, function(number)
        return dynamic_layers.storedName(layerInfo, number)
    end)

    local parts = {}
    for _, layer in ipairs(layers or {}) do
        local isLive = (layer.articulations or {})[1] and layer.articulations[1].live
        if not isLive and shown[layer.number] ~= false then
            local place = merged[layer.number]
            parts[#parts + 1] = (place and nameOfPlace(layers, layer.number, place)) or ""
        end
    end
    return export.joinParts(parts)
end

--------------------------------------------------------------------------------
-- The takes
--------------------------------------------------------------------------------
--
-- Each of the three walks a take and answers with what it would do. An edit is one of:
--
--   { kind = "setText",  index = n, msg = "...", ppq = p, type = 15 }  rewritten
--   { kind = "addText",  ppq = n, msg = "..." }     a new event
--   { kind = "delText",  index = n }                an event that goes
--
-- Indices are into the take's text events as they stand; deletions are applied highest
-- first, which `export.commit` does.

-- Every text event of a take, with its index, in the order REAPER holds them.
function export.textEvents(take)
    local out = {}
    local _, _, _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, selected, muted, ppq, kind, msg = reaper.MIDI_GetTextSysexEvt(take, i)
        if ok then
            out[#out + 1] = { index = i, selected = selected, muted = muted,
                              ppq = ppq, kind = kind, msg = msg }
        end
    end
    return out
end

-- Every note of a take, in time order, with the text event that belongs to it.
--
-- REAPER ties a note and its notation together by channel, pitch and position, which is
-- what getNoteText compares; the same three here.
function export.notesOf(take, selectedOnly)
    local events = export.textEvents(take)
    local byKey = {}
    for _, event in ipairs(events) do
        if event.kind == 15 then
            local note = notation_text.parseNote(event.msg)
            if note then
                byKey[note.chan .. ":" .. note.pitch .. ":" .. math.floor(event.ppq + 0.5)] = {
                    event = event, note = note }
            end
        end
    end

    local out = {}
    local _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, selected, muted, ppq, endPpq, chan, pitch, vel = reaper.MIDI_GetNote(take, i)
        if ok and (not selectedOnly or selected) then
            local found = byKey[chan .. ":" .. pitch .. ":" .. math.floor(ppq + 0.5)]
            out[#out + 1] = {
                index = i, selected = selected, muted = muted,
                ppq = ppq, endPpq = endPpq, chan = chan, pitch = pitch, vel = vel,
                event = found and found.event or nil,
                note = found and found.note or nil,
            }
        end
    end
    table.sort(out, function(a, b)
        if a.ppq ~= b.ppq then return a.ppq < b.ppq end
        return a.pitch < b.pitch
    end)
    return out
end

-- Whether any note in the take is selected, which is what decides whose notes a conversion
-- is about: the selected ones where there are any, every note where there are none.
function export.anySelected(take)
    local _, count = reaper.MIDI_CountEvts(take)
    for i = 0, count - 1 do
        local ok, selected = reaper.MIDI_GetNote(take, i)
        if ok and selected then return true end
    end
    return false
end

--------------------------------------------------------------------------------
-- Articulation text -> notation
--------------------------------------------------------------------------------

-- ctx = { notation = grid, layers = layer list, layerInfo = }
--
-- The articulation text comes OFF as it is read, the same way the markings do going the
-- other way. A note that says marcato and is also named "Long / Marcato" says it twice --
-- once for the eye and once for the sampler -- and the score is what this direction is for.
--
-- Every note it touches comes out with a staff and a stem, read or not. See
-- notation_text.ENGRAVING_FLOOR: that is what a part REAPER engraved looks like, and it is
-- what lets the generated script see a note whose articulation is the Default row.
--
-- Returns the edits and a report:
--   { converted, skipped, engraved, staff, uncovered = { {layer, title} },
--     noWord = { marking }, unplaced = { part } }
--
-- `engraved` is the notes nothing was read from that got the staff and stem anyway.

-- Which note begins each slur, which carry it on, and which ends it.
--
-- A slur is a phrase ACROSS notes -- `phrase <n> slur begin|continue|end`, one field on
-- every note under it -- so it is a run and not a mark, and no note on its own can say
-- where it belongs in one. A run is the notes wanting a slur in a row within one channel.
-- A chord counts as one place in the run rather than several, since a slur is drawn over
-- the phrase and the notes of a chord all sit at the same place in it.
--
-- Sets `where` on every plan in a run of two places or more, and leaves a run of one place
-- without one -- a slur from a note to itself is not a slur, and the caller says so instead.
function export.spanSlurs(plans)
    local byChan = {}
    for _, plan in ipairs(plans or {}) do
        local chan = plan.entry.chan
        byChan[chan] = byChan[chan] or {}
        table.insert(byChan[chan], plan)
    end

    for _, list in pairs(byChan) do
        local run = {}

        local function close()
            local places = {}
            for _, plan in ipairs(run) do
                if places[#places] ~= plan.entry.ppq then
                    places[#places + 1] = plan.entry.ppq
                end
            end
            if #places > 1 then
                for _, plan in ipairs(run) do
                    if plan.entry.ppq == places[1] then plan.where = "begin"
                    elseif plan.entry.ppq == places[#places] then plan.where = "end"
                    else plan.where = "continue" end
                end
            end
            run = {}
        end

        for _, plan in ipairs(list) do
            if plan.slur then run[#run + 1] = plan else close() end
        end
        close()
    end
end

function export.planToNotation(take, ctx, selectedOnly)
    local edits = {}
    local report = { converted = 0, skipped = 0, engraved = 0, staff = 0,
                     uncovered = {}, noWord = {}, lonely = {}, unplaced = {} }

    local seenNoWord, seenMissing, seenUnplaced, seenLonely = {}, {}, {}, {}
    local staffAt = export.staffStates(take)
    local standingStaff = nil

    -- Read every note before writing any of it, because a slur spans notes and no note read
    -- on its own knows whether it begins one, carries it on or ends it.
    local plans = {}
    for _, entry in ipairs(export.notesOf(take, selectedOnly)) do
        local text = entry.note and notation_text.articulationTextOn(entry.note)
        local plan = { entry = entry, text = text, markings = {} }

        if text then
            local wanted, unplaced = export.wantedFrom(text, ctx.layers)
            for _, part in ipairs(unplaced) do
                if not seenUnplaced[part] then
                    seenUnplaced[part] = true
                    report.unplaced[#report.unplaced + 1] = part
                end
            end

            local markings, uncovered, noWord = export.plan(ctx.notation, wanted, ctx.layers)
            plan.markings = markings

            for _, miss in ipairs(uncovered) do
                local key = miss.layer .. "\0" .. miss.title
                if not seenMissing[key] then
                    seenMissing[key] = true
                    report.uncovered[#report.uncovered + 1] = miss
                end
            end
            for _, marking in ipairs(noWord) do
                if not seenNoWord[marking] then
                    seenNoWord[marking] = true
                    report.noWord[#report.noWord + 1] = marking
                end
            end

            for _, marking in ipairs(markings) do
                if notation_text.keyFor(marking) == "phrase" then plan.slur = marking end
            end
        end

        plans[#plans + 1] = plan
    end

    export.spanSlurs(plans)

    for _, plan in ipairs(plans) do
        local entry = plan.entry

        -- The fields it comes out with. A note this read a name off loses that name and the
        -- marks about to be written again; a note it read nothing from keeps everything it
        -- had, since nothing was converted on it to make any of it wrong.
        local fields = {}
        for _, field in ipairs(entry.note and entry.note.fields or {}) do
            local mine = field.k == "text" or notation_text.isMarkingKey(field.k)
            if not (plan.text and mine) then fields[#fields + 1] = field end
        end

        local staffWanted = nil
        for _, marking in ipairs(plan.markings) do
            local key = notation_text.keyFor(marking)
            local token = notation_text.tokenFor(marking)
            if key == "articulation" or key == "ornament" then
                fields[#fields + 1] = { k = key, a = { token } }
            elseif key == "track" then
                staffWanted = token
            end
        end

        if plan.where then
            fields[#fields + 1] = { k = "phrase", a = { "1", "slur", plan.where } }
        elseif plan.slur and not seenLonely[plan.slur] then
            -- Wanted one and had nowhere to draw it to: nothing before or after it wants the
            -- same. Said rather than written, so whoever asked can draw it by hand. This is
            -- not the same as having no word -- REAPER has one; this note has no phrase.
            seenLonely[plan.slur] = true
            report.lonely[#report.lonely + 1] = plan.slur
        end

        -- A staff and a stem on every note, which is what REAPER engraves itself and what
        -- makes the note visible to the generated script. Only where the note has none: a
        -- stem somebody turned by hand is engraving and is not overwritten.
        local has = {}
        for _, field in ipairs(fields) do has[field.k] = true end
        for _, floor in ipairs(notation_text.ENGRAVING_FLOOR) do
            if not has[floor.k] then
                fields[#fields + 1] = { k = floor.k, a = { floor.a[1] } }
            end
        end

        -- A staff state is written where the standing state CHANGES, which is what a score
        -- looks like -- one "pizz." at the top of the passage, not one per note. A state
        -- already standing at this point counts as written, so converting a take twice does
        -- not stack up events.
        standingStaff = staffAt(entry.ppq) or standingStaff
        if staffWanted and staffWanted ~= standingStaff then
            standingStaff = staffWanted
            edits[#edits + 1] = { kind = "addText", ppq = entry.ppq,
                                  msg = notation_text.buildTrack("text", staffWanted) }
            report.staff = report.staff + 1
        end

        -- Nothing is written where nothing would change. A note that already says what it
        -- would be made to say costs no edit, which is what keeps a second run cheap and
        -- keeps the count of what happened honest.
        local msg = notation_text.buildNote(entry.chan, entry.pitch, fields)
        local was = entry.note and notation_text.rebuild(entry.note) or nil
        if msg ~= was then
            if entry.event then
                if msg then
                    edits[#edits + 1] = { kind = "setText", index = entry.event.index,
                                          msg = msg, ppq = entry.event.ppq,
                                          type = entry.event.kind or 15 }
                else
                    edits[#edits + 1] = { kind = "delText", index = entry.event.index }
                end
            elseif msg then
                edits[#edits + 1] = { kind = "addText", ppq = entry.ppq, msg = msg }
            end
            if not plan.text then report.engraved = report.engraved + 1 end
        end

        if plan.text then
            report.converted = report.converted + 1
        else
            report.skipped = report.skipped + 1
        end
    end

    return edits, report
end

--------------------------------------------------------------------------------
-- Notation -> articulation text
--------------------------------------------------------------------------------

-- ctx also carries `standing`: layer -> place, what the sliders are on, for the layers no
-- marking and no Default row names.
function export.planToText(take, ctx, selectedOnly)
    local edits = {}
    local report = { converted = 0, skipped = 0, overruled = {}, staff = 0 }

    local staffAt = export.staffStates(take)
    local seenClash = {}

    for _, entry in ipairs(export.notesOf(take, selectedOnly)) do
        local markings = entry.note and notation_text.markingsOn(entry.note) or {}

        -- Whatever staff state is standing goes in with them. A state holds from its event
        -- until something cancels it, so what matters is which one is standing where the
        -- note is -- the same question the generated script answers with
        -- #trackArticulationActive.
        local standingStaff = staffAt(entry.ppq)
        if standingStaff then
            local marking = notation_text.markingFor("track", standingStaff)
            if marking then
                markings[#markings + 1] = marking
                report.staff = report.staff + 1
            end
        end

        -- A note with no marking on it is not nothing: it is what the map plays where the
        -- score says nothing, which is exactly what the Default row is. So it is converted
        -- too wherever the grid has one -- and skipped only where there is neither a marking
        -- nor a default, since then there is nothing to name it from.
        -- ...and a note already carrying a name, with nothing on it to read, keeps it.
        -- The Default row is for a score that says nothing about a note, not for undoing a
        -- name that is already there. Since the markings now come off as they are read,
        -- without this a second run over the same take would find no markings anywhere and
        -- put every note it had just named back to the default.
        local named = entry.note and notation_text.articulationTextOn(entry.note)
        if #markings == 0 and (named or not notation_grid.hasDefault(ctx.notation)) then
            report.skipped = report.skipped + 1
        else
            local selected, overruled =
                notation_grid.resolve(ctx.notation, markings, ctx.layers)
            for _, clash in ipairs(overruled) do
                local key = clash.layer .. "\0" .. clash.kept .. "\0" .. clash.over
                if not seenClash[key] then
                    seenClash[key] = true
                    report.overruled[#report.overruled + 1] = clash
                end
            end

            local name = export.nameFor(ctx.layers, selected, ctx.standing, ctx.layerInfo)

            -- The note comes out carrying its name and nothing else. The markings go with
            -- the reading -- what they said is in the name now, and a note carrying both
            -- says it twice -- and the engraving goes with them, because the generated
            -- script reads these events as articulation text and a staff or a stem sitting
            -- in one is read as something the score said.
            --
            -- This is the direction that ends at the sampler. Engraving belongs to the part,
            -- and the part is what the OTHER direction writes.
            local fields = {}
            if name ~= "" then fields[#fields + 1] = { k = "text", a = { name } } end

            local msg = notation_text.buildNote(entry.chan, entry.pitch, fields)
            if entry.event then
                if msg then
                    edits[#edits + 1] = { kind = "setText", index = entry.event.index, msg = msg,
                                      ppq = entry.event.ppq, type = entry.event.kind or 15 }
                else
                    edits[#edits + 1] = { kind = "delText", index = entry.event.index }
                end
            elseif msg then
                edits[#edits + 1] = { kind = "addText", ppq = entry.ppq, msg = msg }
            end
            report.converted = report.converted + 1
        end
    end

    return edits, report
end

-- Which staff text is standing at a position.
--
-- Read in one pass and answered from the list, because a staff event is a state and every
-- note of the take asks about it -- reading the take's events again per note turned a
-- conversion into something quadratic in the number of notes.
--
-- Answers nothing before the take's first staff event. A state standing from an earlier item
-- is invisible here, which is situation 10 in the note and is not fixable from one take.
function export.staffStates(take)
    local events = {}
    for _, event in ipairs(export.textEvents(take)) do
        if event.kind == 15 then
            local trac = notation_text.parseTrack(event.msg)
            if trac and trac.kind == "text" and trac.value then
                events[#events + 1] = { ppq = event.ppq, value = trac.value }
            end
        end
    end
    table.sort(events, function(a, b) return a.ppq < b.ppq end)

    return function(ppq)
        local standing = nil
        for _, event in ipairs(events) do
            if event.ppq <= ppq then standing = event.value else break end
        end
        return standing
    end
end

--------------------------------------------------------------------------------
-- Stripping
--------------------------------------------------------------------------------

-- Every articulation text in the take goes; the markings and the engraving stay.
--
-- For a take that has been converted to notation and is going out to a score: an
-- articulation the grid has no marking for leaves its name behind, and a name drawn above
-- the staff is not what anybody wants in a part.
function export.planStrip(take, selectedOnly)
    local edits = {}
    local report = { stripped = 0, kept = 0 }

    for _, entry in ipairs(export.notesOf(take, selectedOnly)) do
        if entry.note and notation_text.articulationTextOn(entry.note) then
            local fields = {}
            for _, field in ipairs(entry.note.fields) do
                if field.k ~= "text" then fields[#fields + 1] = field end
            end
            local msg = notation_text.buildNote(entry.chan, entry.pitch, fields)
            if msg then
                edits[#edits + 1] = { kind = "setText", index = entry.event.index, msg = msg,
                                      ppq = entry.event.ppq, type = entry.event.kind or 15 }
                report.kept = report.kept + 1
            else
                edits[#edits + 1] = { kind = "delText", index = entry.event.index }
            end
            report.stripped = report.stripped + 1
        end
    end

    return edits, report
end

-- The score's markings come off; this package's name and the engraving stay.
--
-- The other half of stripping. A take converted to articulation text has no use for the
-- markings it was read from, and a take going out to a sampler has no use for them at all
-- -- but a stem or a beam somebody set by hand is not notation text and does not go.
function export.planStripNotation(take, selectedOnly)
    local edits = {}
    local report = { stripped = 0, kept = 0 }

    for _, entry in ipairs(export.notesOf(take, selectedOnly)) do
        if entry.note and #notation_text.markingsOn(entry.note) > 0 then
            local fields = {}
            for _, field in ipairs(entry.note.fields) do
                if not notation_text.isMarkingKey(field.k) then fields[#fields + 1] = field end
            end
            local msg = notation_text.buildNote(entry.chan, entry.pitch, fields)
            if msg then
                edits[#edits + 1] = { kind = "setText", index = entry.event.index, msg = msg,
                                      ppq = entry.event.ppq, type = entry.event.kind or 15 }
                report.kept = report.kept + 1
            else
                edits[#edits + 1] = { kind = "delText", index = entry.event.index }
            end
            report.stripped = report.stripped + 1
        end
    end

    return edits, report
end

-- Everything REAPER wrote on the note, engraving and all.
--
-- This is REAPER's own "Remove all notation for selected notes" done here instead, because
-- REAPER's needs a MIDI editor open and only ever means the selected notes. This one works
-- wherever a take can be reached -- a selected item, an inline editor, the arrange view --
-- and where no note is selected it means all of them, as everything else on this menu does.
function export.planRemoveNotation(take, selectedOnly)
    local edits = {}
    local report = { stripped = 0, kept = 0, staff = 0 }

    local from, to = nil, nil
    for _, entry in ipairs(export.notesOf(take, selectedOnly)) do
        if entry.event then
            edits[#edits + 1] = { kind = "delText", index = entry.event.index }
            report.stripped = report.stripped + 1
        end
        from = math.min(from or entry.ppq, entry.ppq)
        to = math.max(to or entry.ppq, entry.ppq)
    end

    -- The staff text with it. A "pizz." written on the staff is notation as much as a mark
    -- on a note is, and it is on no note at all, so nothing above reaches it.
    --
    -- Where the whole take is being cleared, all of it goes. Where only some notes are
    -- picked, only the states standing over those notes go: a state is not a property of
    -- the notes under it, and one sitting away from what was picked is about a passage
    -- nobody asked about.
    if not selectedOnly then from, to = -math.huge, math.huge end
    if from then
        for _, event in ipairs(export.textEvents(take)) do
            if event.kind == 15 and notation_text.parseTrack(event.msg)
                    and event.ppq >= from and event.ppq <= to then
                edits[#edits + 1] = { kind = "delText", index = event.index }
                report.staff = report.staff + 1
            end
        end
    end

    return edits, report
end

--------------------------------------------------------------------------------
-- Committing
--------------------------------------------------------------------------------

-- Deletions highest index first, so the indices of the ones still to go do not move.
-- Rewrites before them, additions after, because an addition renumbers everything.
function export.commit(take, edits)
    if not take or #(edits or {}) == 0 then return false end

    local refused = 0
    for _, edit in ipairs(edits) do
        if edit.kind == "setText" then
            -- The position and the type go in with the message, rather than nil for "leave
            -- as it is". REAPER documents a nil property as one it will not set, and takes
            -- the call either way -- but with those two left out it writes nothing at all
            -- and still answers true. Every working MIDI_SetTextSysexEvt in this package
            -- passes them; this was the one that did not, which is why a conversion could
            -- resolve all fourteen notes correctly and change nothing.
            if not reaper.MIDI_SetTextSysexEvt(take, edit.index, nil, nil, edit.ppq,
                    edit.type or 15, edit.msg, true) then
                refused = refused + 1
            end
        end
    end

    -- Two notes of the same pitch at the same tick -- a double entry, or a paste on top of
    -- itself -- are paired with one and the same event, so each of them asks for that event
    -- to go. Deleting an index twice takes out whatever moved into its place, which belongs
    -- to another note entirely, so an index is deleted once however many notes asked.
    local deletions, asked = {}, {}
    for _, edit in ipairs(edits) do
        if edit.kind == "delText" and not asked[edit.index] then
            asked[edit.index] = true
            deletions[#deletions + 1] = edit.index
        end
    end
    table.sort(deletions, function(a, b) return a > b end)
    for _, index in ipairs(deletions) do
        reaper.MIDI_DeleteTextSysexEvt(take, index)
    end

    for _, edit in ipairs(edits) do
        if edit.kind == "addText" then
            if not reaper.MIDI_InsertTextSysexEvt(take, false, false, edit.ppq, 15, edit.msg) then
                refused = refused + 1
            end
        end
    end

    -- A lane's points, for the dynamics written out as CC. They are numbered apart from the
    -- text events, so none of this moves an index above: the old points go highest first,
    -- for the same reason the text ones do, and the new ones go in after.
    local ccGone, ccAsked = {}, {}
    for _, edit in ipairs(edits) do
        if edit.kind == "delCC" and not ccAsked[edit.index] then
            ccAsked[edit.index] = true
            ccGone[#ccGone + 1] = edit.index
        end
    end
    table.sort(ccGone, function(a, b) return a > b end)
    for _, index in ipairs(ccGone) do
        reaper.MIDI_DeleteCC(take, index)
    end

    -- A point's shape cannot go in with the point: MIDI_InsertCC has nowhere to say it, and
    -- MIDI_SetCCShape wants an index the point does not have until the take is sorted. So
    -- the shapes are kept by where each point is, and set once the points can be found.
    local shapes, shaped = {}, false
    for _, edit in ipairs(edits) do
        if edit.kind == "addCC" then
            local chan = edit.chan or 0
            if reaper.MIDI_InsertCC(take, false, false, edit.ppq, 176, chan, edit.cc,
                    edit.value) then
                if (edit.shape or 0) ~= 0 then
                    shapes[edit.cc .. "|" .. chan .. "|" .. math.floor(edit.ppq + 0.5)] = edit.shape
                    shaped = true
                end
            else
                refused = refused + 1
            end
        end
    end

    -- A note's velocity, for the dynamics again. Nothing else about the note is said, so
    -- nothing else about it changes.
    for _, edit in ipairs(edits) do
        if edit.kind == "setVel" then
            if not reaper.MIDI_SetNote(take, edit.index, nil, nil, nil, nil, nil, nil,
                    edit.velocity, true) then
                refused = refused + 1
            end
        end
    end

    reaper.MIDI_Sort(take)

    if shaped then
        local _, _, ccCount = reaper.MIDI_CountEvts(take)
        for i = 0, ccCount - 1 do
            local ok, _, _, ppq, chanmsg, chan, number = reaper.MIDI_GetCC(take, i)
            if ok and chanmsg == 176 then
                local shape = shapes[number .. "|" .. chan .. "|" .. math.floor(ppq + 0.5)]
                if shape then reaper.MIDI_SetCCShape(take, i, shape, 0, true) end
            end
        end
        reaper.MIDI_Sort(take)
    end

    -- What REAPER actually took, not merely that there was something to hand it. Answering
    -- true for a write that never happened is how a conversion came to look like it had
    -- done nothing at all, with nothing anywhere saying otherwise.
    return refused == 0, refused
end

--------------------------------------------------------------------------------
-- Driving it from a menu
--------------------------------------------------------------------------------

-- What a conversion needs to know about the track's script.
--
-- `read` is readArticulationScript, passed in rather than reached for: it is a global in the
-- surfaces, and a module that reached for a global could not be tested without one.
--
--   notation   the grid, off layerInfo, where the map carries one
--   layers     the script's layers, each with what it holds
--   layerInfo  the arrangement, for working out which layers are on show
--   standing   what each slider is on, for the layers nothing in the score names
--
-- The map's own settings go on afterwards, by the caller: `read` assigns them to a global as
-- it reads, so there is nothing to collect here that would not be a frame out of date.
function export.contextFor(track, read)
    if not track or not read then return nil, "No track." end

    local _, triggerTableLayers, _, artSliders, _, _, layerInfo = read(track)
    if not triggerTableLayers or #triggerTableLayers == 0 then
        return nil, "No articulation script on this track."
    end

    local layers = {}
    for number = 1, #triggerTableLayers do
        if triggerTableLayers[number] then
            layers[#layers + 1] = { number = number,
                                    articulations = triggerTableLayers[number] }
        end
    end

    local notation = (layerInfo and layerInfo.notation) or {}

    -- The sliders as they stand. A layer the score says nothing about keeps what it is on,
    -- which is the additive rule the whole grid is built on.
    local standing = {}
    for i, slider in ipairs(artSliders or {}) do
        local number = slider.layer or i
        if slider.fxNumber then
            local idx = reaper.TrackFX_GetParam(track, slider.fxNumber, slider.param)
            standing[number] = math.floor(idx) + 1
        end
    end

    return { notation = notation, layers = layers, layerInfo = layerInfo,
             standing = standing, artSliders = artSliders }
end

-- The takes a conversion is about: every selected item's, or the MIDI editor's where no item
-- is selected. Within a take it is the selected notes where there are any and every note
-- where there are none, which is what `selectedOnly` comes back as per take.
function export.takes(midiEditor, focusedTake)
    local out, seen = {}, {}

    local function add(take)
        if take and reaper.TakeIsMIDI(take) and not seen[tostring(take)] then
            seen[tostring(take)] = true
            out[#out + 1] = take
        end
    end

    for i = 0, reaper.CountSelectedMediaItems(0) - 1 do
        add(reaper.GetActiveTake(reaper.GetSelectedMediaItem(0, i)))
    end
    if #out == 0 and midiEditor then
        add(reaper.MIDIEditor_GetTake(midiEditor))
    end
    -- The take being focused, where neither of those found anything. An item opened inline
    -- is the case this is for: it is edited in the arrange view with no MIDI editor to ask,
    -- and it is not necessarily selected either -- clicking into an inline editor does not
    -- have to select the item it belongs to.
    if #out == 0 then
        add(focusedTake)
    end
    return out
end

-- The three, by name, over a list of takes, as one undo point.
--
-- Answers with a merged report and the number of takes something happened in, so a caller
-- can say what it did without knowing how any of it works.
local PLANNERS = {
    toNotation = function(take, ctx, selectedOnly)
        return export.planToNotation(take, ctx, selectedOnly)
    end,
    toText = function(take, ctx, selectedOnly)
        return export.planToText(take, ctx, selectedOnly)
    end,
    strip = function(take, _, selectedOnly)
        return export.planStrip(take, selectedOnly)
    end,
    stripNotation = function(take, _, selectedOnly)
        return export.planStripNotation(take, selectedOnly)
    end,
    removeNotation = function(take, _, selectedOnly)
        return export.planRemoveNotation(take, selectedOnly)
    end,
    -- Not a conversion between the two texts at all, but it belongs on the same menu and
    -- wants the same undo block and the same per-take walk, so it is driven from here.
    -- Loaded when asked for, because it is no use to a caller doing anything else.
    dynamics = function(take, ctx)
        local ok, fromMidi = pcall(require, "dynamics_from_midi")
        if not ok then return {}, { markings = 0 } end
        return fromMidi.plan(take, ctx and ctx.instrumentSettings)
    end,
    removeDynamics = function(take)
        local ok, fromMidi = pcall(require, "dynamics_from_midi")
        if not ok then return {}, { removed = 0 } end
        return fromMidi.planRemove(take)
    end,
    -- The other way round from `dynamics`: the markings a score carries, written into the
    -- lanes the map's Dynamics tab names.
    dynamicsToCC = function(take, ctx)
        local ok, toMidi = pcall(require, "dynamics_to_midi")
        if not ok then return {}, { markings = 0 } end
        return toMidi.plan(take, ctx and ctx.instrumentSettings)
    end,
}

export.UNDO = {
    toNotation = "Articulation text to notation",
    toText     = "Notation to articulation text",
    strip      = "Strip articulation text",
    stripNotation = "Strip notation text",
    removeNotation = "Remove all notation",
    dynamics   = "Generate dynamic markings",
    removeDynamics = "Remove dynamic markings",
    dynamicsToCC = "Dynamic markings to CC",
}

function export.run(what, ctx, takes)
    local planner = PLANNERS[what]
    if not planner then return nil, "Nothing to do." end

    local merged = { converted = 0, skipped = 0, stripped = 0, kept = 0, staff = 0,
                     engraved = 0, markings = 0, gradual = 0, points = 0, removed = 0,
                     replaced = 0, stranded = 0, accents = 0, velocities = 0, off = {},
                     uncovered = {}, noWord = {}, lonely = {}, unplaced = {},
                     overruled = {}, unread = {}, takes = 0 }

    local function gather(into, from, key)
        for _, entry in ipairs(from or {}) do
            local name = key and key(entry) or tostring(entry)
            if not into.seen then into.seen = {} end
            if not into.seen[name] then
                into.seen[name] = true
                into[#into + 1] = entry
            end
        end
    end

    reaper.Undo_BeginBlock()
    for _, take in ipairs(takes or {}) do
        -- ctx may be a function of the take rather than one context for all of them. A
        -- conversion acts on selected items, and selecting an item does not select the
        -- track it is on, so the map the surface is showing is not necessarily the map
        -- the notes belong to -- and writing one map's names onto another map's notes is
        -- worse than writing nothing.
        local useCtx = ctx
        if type(ctx) == "function" then useCtx = ctx(take) end
        if not useCtx then
            merged.noScript = (merged.noScript or 0) + 1
            goto continue
        end
        local selectedOnly = export.anySelected(take)
        local edits, report = planner(take, useCtx, selectedOnly)
        -- What REAPER took, and what it would not. A refusal used to be invisible: commit
        -- answered true for having had something to hand over, so a take that came back
        -- byte for byte as it went in reported as converted.
        local landed, refused = export.commit(take, edits)
        merged.refused = (merged.refused or 0) + (refused or 0)
        if landed or (refused or 0) < #(edits or {}) then
            merged.takes = merged.takes + 1
            pcall(mirror.mirror_notation_to_unique_text_events, take)
        end
        for _, field in ipairs({ "converted", "skipped", "stripped", "kept", "staff",
                                 "engraved", "markings", "gradual", "points", "removed",
                                 "replaced", "stranded", "accents", "velocities" }) do
            merged[field] = merged[field] + (report[field] or 0)
        end
        -- Which lane the dynamics were read from, and whether the map had numbers of its
        -- own. Not summed: they are the same answer for every take of one track.
        merged.from = merged.from or report.from
        -- And which lanes they were written to, going the other way.
        merged.to = merged.to or report.to
        if report.standard ~= nil then merged.standard = report.standard end
        if report.fallback ~= nil then merged.fallback = report.fallback end
        gather(merged.uncovered, report.uncovered,
            function(entry) return entry.layer .. "\0" .. entry.title end)
        gather(merged.noWord, report.noWord)
        gather(merged.lonely, report.lonely)
        gather(merged.unread, report.unread)
        gather(merged.off, report.off)
        gather(merged.unplaced, report.unplaced)
        gather(merged.overruled, report.overruled,
            function(entry) return entry.layer .. "\0" .. entry.kept .. "\0" .. entry.over end)
        ::continue::
    end
    reaper.Undo_EndBlock(export.UNDO[what] or "Notation", -1)

    for _, list in ipairs({ merged.uncovered, merged.noWord, merged.lonely,
                            merged.unplaced, merged.overruled, merged.unread,
                            merged.off }) do
        list.seen = nil
    end
    return merged
end

-- The report as one line of plain words, for a menu that has just run one.
function export.summary(what, report, layerName)
    if not report then return "" end
    local said = {}

    if what == "removeDynamics" then
        said[#said + 1] = report.removed == 0 and "no dynamic markings to remove"
            or (report.removed ..
                (report.removed == 1 and " dynamic marking" or " dynamic markings") ..
                " removed")
    elseif what == "dynamics" then
        if report.markings == 0 then
            said[#said + 1] = report.from
                and "nothing to read -- the lane is flat or too short"
                or "no CC lane and no notes to read"
        else
            said[#said + 1] = report.markings ..
                (report.markings == 1 and " marking" or " markings") ..
                " from " .. tostring(report.from)
            if report.gradual > 0 then
                said[#said + 1] = report.gradual ..
                    (report.gradual == 1 and " hairpin" or " hairpins")
            end
            if report.standard then
                said[#said + 1] = "read with the standard dynamics, since this map sets none"
            end
        end
    elseif what == "dynamicsToCC" then
        if report.markings == 0 then
            said[#said + 1] = "no dynamic markings to read"
        else
            -- Read and nothing to show for it is its own answer: a hairpin on its own with
            -- nowhere to run. "Written as 0 points" would be true and would say nothing.
            if (report.points or 0) == 0 then
                said[#said + 1] = report.markings ..
                    (report.markings == 1 and " marking" or " markings") ..
                    " read and nothing to write"
            else
                said[#said + 1] = report.markings ..
                    (report.markings == 1 and " marking" or " markings") ..
                    " written to " .. tostring(report.to) .. " as " .. report.points ..
                    (report.points == 1 and " point" or " points")
            end
            if report.gradual > 0 then
                said[#said + 1] = report.gradual ..
                    (report.gradual == 1 and " hairpin" or " hairpins")
            end
            if (report.accents or 0) > 0 then
                said[#said + 1] = report.accents ..
                    (report.accents == 1 and " accent" or " accents")
            end
            if (report.velocities or 0) > 0 then
                said[#said + 1] = report.velocities ..
                    (report.velocities == 1 and " note" or " notes") .. " given a velocity"
            end
            if (report.stranded or 0) > 0 then
                said[#said + 1] = report.stranded ..
                    (report.stranded == 1 and " hairpin" or " hairpins") ..
                    " with no length and nothing after to run to"
            end
            -- Whose numbers the lane was written with, where they were not the map's --
            -- and only where a lane was written, since it explains nothing otherwise.
            if (report.points or 0) > 0 then
                if report.standard then
                    said[#said + 1] = "by the standard dynamics, since this map sets none"
                elseif report.fallback then
                    said[#said + 1] =
                        "by the standard numbers, since this map's dynamics name no CC"
                end
            end
        end
    elseif what == "strip" or what == "stripNotation" then
        said[#said + 1] = report.stripped .. (report.stripped == 1 and " note" or " notes")
            .. " stripped"
    elseif what == "removeNotation" then
        said[#said + 1] = (report.stripped == 0 and (report.staff or 0) == 0)
            and "no notation to remove"
            or (report.stripped .. (report.stripped == 1 and " note" or " notes")
                .. " cleared of notation")
        if (report.staff or 0) > 0 then
            said[#said + 1] = report.staff ..
                (report.staff == 1 and " staff text" or " staff texts") .. " with them"
        end
    else
        said[#said + 1] = report.converted .. (report.converted == 1 and " note" or " notes")
            .. " converted"
        if report.skipped > 0 then
            said[#said + 1] = report.skipped .. " left alone"
        end
        if report.staff > 0 then
            said[#said + 1] = report.staff .. " staff " .. (report.staff == 1 and "text" or "texts")
        end
        if (report.engraved or 0) > 0 then
            said[#said + 1] = report.engraved .. " given a staff and a stem"
        end
    end

    for _, miss in ipairs(report.uncovered or {}) do
        said[#said + 1] = "no marking for " .. (layerName and layerName(miss.layer) or ("layer " .. miss.layer))
            .. " on " .. miss.title
    end
    for _, marking in ipairs(report.noWord or {}) do
        said[#said + 1] = marking .. " has no word REAPER writes"
    end
    for _, marking in ipairs(report.lonely or {}) do
        said[#said + 1] = marking .. " wanted on a note with nothing beside it to span to"
    end
    for _, token in ipairs(report.unread or {}) do
        said[#said + 1] = "'" .. token .. "' is not a level, an accent or a hairpin, and was left"
    end
    for _, token in ipairs(report.off or {}) do
        said[#said + 1] = (token == "accent" and "accents on notes are" or ("'" .. token .. "' is"))
            .. " switched off in this script's dynamics, and "
            .. (token == "accent" and "were left" or "was left")
    end
    for _, part in ipairs(report.unplaced or {}) do
        said[#said + 1] = "'" .. part .. "' is in no layer of this script"
    end
    for _, clash in ipairs(report.overruled or {}) do
        said[#said + 1] = clash.kept .. " beat " .. clash.over
    end
    -- A take whose own track has no articulation script. Said, not silently passed over:
    -- it is the one outcome where everything looks right and nothing is written, and
    -- without the line there is nothing at all to go on.
    -- A write REAPER would not take. Said before anything else that went wrong, because
    -- nothing else matters if the notes never changed.
    if (report.refused or 0) > 0 then
        said[#said + 1] = report.refused ..
            (report.refused == 1 and " write REAPER refused" or " writes REAPER refused")
    end
    if (report.noScript or 0) > 0 then
        said[#said + 1] = report.noScript ..
            (report.noScript == 1 and " take is" or " takes are") ..
            " on a track with no articulation script"
    end

    return table.concat(said, ", ") .. "."
end

return export
