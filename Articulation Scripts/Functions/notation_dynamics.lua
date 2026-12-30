-- @noindex
--
-- What an instrument's dynamics are, and what MIDI says them.
--
-- A playing technique is a marking on a note; a dynamic is a level the whole instrument is
-- at, and it is said in MIDI by a number rather than by a word. So this is a different kind
-- of table from the notation grid next door: nine levels down the side, and a row per thing
-- that carries them -- the note's velocity, and a CC per lane the library listens to.
--
--   dynamics = {
--       levels = { fff = true, ff = true, ..., n = false },
--       rows = {
--           { kind = "velocity",      from = "ppp", to = "fff", values = { ... } },
--           { kind = "cc", cc = 1,    from = "ppp", to = "fff", values = { ... } },
--           { kind = "cc", cc = 11,   from = "f",   to = "fff", values = { ... } },
--       },
--   }
--
-- `levels` is which dynamics the instrument actually has. A library sampled in three layers
-- has three, and offering a score nine of them would mean six that play the same samples.
--
-- A row's `from` and `to` are the span of the spectrum it speaks about, which is the whole
-- of it for a CC1 that was recorded across every layer and the top of it for a CC11 that
-- only opens up at the loud end. `values` is one number per level inside that span, which is
-- what lets CC1=64 be mf on one library and mp on another -- it is set per level, not worked
-- out from a curve nobody can see.
--
-- Velocity is its own row and does not vote with the rest: a library driven by velocity is
-- driven by velocity, and one driven by CC1 and CC11 together is driven by both. See
-- export.levelFromReading.
--
-- Nothing is stored until somebody sets something. A map with no dynamics at all reads back
-- as nil, which is what export.standard is for: the generated markings then come off a
-- standard table rather than off nothing.

local export = {}

--------------------------------------------------------------------------------
-- The levels
--------------------------------------------------------------------------------

-- Loudest first, which is how a dynamic is drawn down the side of the panel and how anybody
-- reading a score thinks of it. `n` is niente -- nothing at all -- and so is the quietest.
export.LEVELS = { "fff", "ff", "f", "mf", "mp", "p", "pp", "ppp", "n" }

export.LABELS = {
    fff = "FFF", ff = "FF", f = "F", mf = "MF", mp = "MP",
    p = "P", pp = "PP", ppp = "PPP", n = "N",
}

-- What a score writes for each, which is also what a TRAC dynamic event carries.
export.TOKENS = {
    fff = "fff", ff = "ff", f = "f", mf = "mf", mp = "mp",
    p = "p", pp = "pp", ppp = "ppp", n = "n",
}

local INDEX = {}
for i, level in ipairs(export.LEVELS) do INDEX[level] = i end

-- Where a level sits, counting from the loudest. Nil for anything that is not a level, so a
-- caller can offer it a word out of a score and act on what comes back.
function export.indexOf(level)
    return INDEX[tostring(level or ""):lower()]
end

function export.isLevel(level)
    return export.indexOf(level) ~= nil
end

-- Whether one level is louder than another.
function export.louder(one, other)
    local a, b = export.indexOf(one), export.indexOf(other)
    if not a or not b then return false end
    return a < b
end

-- A level a step up or down the spectrum, clamped at the ends. What a hairpin moves by.
function export.stepped(level, by)
    local at = export.indexOf(level)
    if not at then return level end
    -- A step UP in loudness is a step DOWN the list, which is the one place the list being
    -- loudest-first has to be said out loud.
    local to = at - (by or 0)
    if to < 1 then to = 1 end
    if to > #export.LEVELS then to = #export.LEVELS end
    return export.LEVELS[to]
end

--------------------------------------------------------------------------------
-- The standard table
--------------------------------------------------------------------------------
--
-- The numbers out of Jesper/Dorico/convert_dynamics_to_cc1.lua, which is the table the
-- Dorico importer has been converting dynamics with. A map that says nothing about its own
-- dynamics is read with these rather than with nothing, so generating markings works on a
-- script that has never been near this tab.
--
-- `n` and `ppp` are both 0 there, deliberately: niente and the quietest audible marking both
-- come out as no CC at all. Reading a value back therefore answers the quieter of the two
-- only where the map has said it has one.

export.STANDARD_VALUES = {
    n = 0, ppp = 0, pp = 15, p = 32, mp = 48, mf = 64, f = 90, ff = 110, fff = 127,
}

-- Niente off: a library with a real silent layer is unusual, and a level that is on and
-- shares its number with the one above is a level the score can never be given.
export.STANDARD_LEVELS = {
    fff = true, ff = true, f = true, mf = true, mp = true,
    p = true, pp = true, ppp = true, n = false,
}

local function copy(from)
    local out = {}
    for key, value in pairs(from or {}) do out[key] = value end
    return out
end

-- A row across the whole spectrum, carrying the standard numbers.
local function standardRow(kind, cc)
    return {
        kind = kind, cc = cc,
        from = export.LEVELS[#export.LEVELS], to = export.LEVELS[1],
        values = copy(export.STANDARD_VALUES),
    }
end

-- What the scripts come with: the levels anybody writes, CC1 across all of them, and
-- velocity saying the same thing.
function export.factory()
    return {
        levels = copy(export.STANDARD_LEVELS),
        rows = { standardRow("cc", 1), standardRow("velocity") },
        standard = true,
    }
end

--------------------------------------------------------------------------------
-- The person's own default
--------------------------------------------------------------------------------
--
-- Somebody whose libraries all want CC11 as well, or who likes their sfz softer, can keep
-- one map's page as what every map with nothing set is read with. Kept with the user rather
-- than in a script, as the conversion's own settings are, and as json -- read back through
-- accentRule, which puts the numbers json makes of "+2" back into words.

export.DEFAULT_SECTION = "articulationMap"
export.DEFAULT_KEY = "notationDynamicsDefault"

local function deepCopy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for key, inner in pairs(value) do out[key] = deepCopy(inner) end
    return out
end

local function json()
    local ok, module = pcall(require, "json")
    return ok and type(module) == "table" and module or nil
end

local function canStore()
    return type(reaper) == "table" and reaper.GetExtState ~= nil
end

-- Read once per string stored, the tab asking every frame.
local stored = { raw = nil, dynamics = nil }
local function storedDefault()
    if not canStore() then return nil end
    local raw = reaper.GetExtState(export.DEFAULT_SECTION, export.DEFAULT_KEY)
    if raw == nil or raw == "" then return nil end
    if raw ~= stored.raw then
        stored.raw, stored.dynamics = raw, nil
        local codec = json()
        local ok, decoded = false, nil
        if codec then ok, decoded = pcall(codec.decodeFromJson, raw) end
        -- Only something with rows and levels: a default that cannot be read is no default,
        -- and the factory one is what is left.
        if ok and type(decoded) == "table" and type(decoded.rows) == "table"
                and #decoded.rows > 0 and type(decoded.levels) == "table" then
            stored.dynamics = decoded
        end
    end
    return stored.dynamics
end

-- Whether the person has kept a default of their own.
function export.hasStoredDefault()
    return storedDefault() ~= nil
end

-- Keeps these dynamics -- the levels, the rows and the accent rules -- as the default.
-- Answers whether it was kept.
function export.storeDefault(dynamics)
    if not canStore() or type(dynamics) ~= "table" or type(dynamics.rows) ~= "table" then
        return false
    end
    local codec = json()
    if not codec then return false end
    local keep = {
        levels = deepCopy(dynamics.levels),
        rows = deepCopy(dynamics.rows),
        accents = deepCopy(dynamics.accents),
    }
    local ok, text = pcall(codec.encodeToJson, keep)
    if not ok or type(text) ~= "string" then return false end
    reaper.SetExtState(export.DEFAULT_SECTION, export.DEFAULT_KEY, text, true)
    return true
end

-- Forgets it, so the factory one is the default again.
function export.forgetDefault()
    if canStore() then
        reaper.DeleteExtState(export.DEFAULT_SECTION, export.DEFAULT_KEY, true)
    end
end

-- What a map with nothing set is read with: the person's own default where they have kept
-- one, the factory one otherwise. Never stored in a map -- it is what nil means -- and a
-- fresh table every time, since the tab writes into what it is given.
function export.standard()
    local own = storedDefault()
    if not own then return export.factory() end
    local dynamics = deepCopy(own)
    dynamics.standard = true
    return dynamics
end

-- The setup a map gets the first time somebody opens the tab and changes anything. The same
-- as the standard one, minus the flag that says nobody has.
function export.defaults()
    local dynamics = export.standard()
    dynamics.standard = nil
    return dynamics
end

-- What to read a map by: its own, or the standard where it has none.
function export.of(instrumentSettings)
    local dynamics = instrumentSettings and instrumentSettings.dynamics
    if type(dynamics) ~= "table" or type(dynamics.rows) ~= "table" then
        return export.standard()
    end
    return dynamics
end

-- Whether the map has said anything itself. What the tab shows as "no dynamics set".
function export.isSet(instrumentSettings)
    local dynamics = instrumentSettings and instrumentSettings.dynamics
    return type(dynamics) == "table" and type(dynamics.rows) == "table"
end

--------------------------------------------------------------------------------
-- The levels in use
--------------------------------------------------------------------------------

-- The levels the instrument has, loudest first.
--
-- A map whose levels table says nothing has all of them: an empty table is a map that has
-- never been asked, not an instrument with no dynamics.
function export.enabled(dynamics)
    local levels = dynamics and dynamics.levels
    local out = {}
    for _, level in ipairs(export.LEVELS) do
        local on = levels and levels[level]
        if on == nil then on = export.STANDARD_LEVELS[level] end
        if on then out[#out + 1] = level end
    end
    return out
end

function export.isEnabled(dynamics, level)
    for _, enabled in ipairs(export.enabled(dynamics)) do
        if enabled == level then return true end
    end
    return false
end

function export.setEnabled(dynamics, level, on)
    dynamics = dynamics or export.defaults()
    dynamics.levels = dynamics.levels or {}
    dynamics.levels[level] = on and true or false
    return dynamics
end

--------------------------------------------------------------------------------
-- The rows
--------------------------------------------------------------------------------

function export.rowsOf(dynamics)
    return (dynamics and dynamics.rows) or {}
end

-- The velocity row, which there is exactly one of.
function export.velocityRow(dynamics)
    for _, row in ipairs(export.rowsOf(dynamics)) do
        if row.kind == "velocity" then return row end
    end
    return nil
end

function export.ccRows(dynamics)
    local out = {}
    for _, row in ipairs(export.rowsOf(dynamics)) do
        if row.kind == "cc" then out[#out + 1] = row end
    end
    return out
end

-- What a row is called, which is what the panel's column heading says.
function export.rowLabel(row)
    if not row then return "" end
    if row.kind == "velocity" then return "Velocity" end
    return "CC" .. tostring(row.cc or 1)
end

-- Whether a row says anything about a level: inside its span, and a level the instrument has.
--
-- The span is given by two levels and read either way round, because a person setting "only
-- the top" may well click the loud end first.
function export.rowCovers(dynamics, row, level)
    if not row or not export.isEnabled(dynamics, level) then return false end
    local at = export.indexOf(level)
    local from = export.indexOf(row.from) or #export.LEVELS
    local to = export.indexOf(row.to) or 1
    if from < to then from, to = to, from end
    return at ~= nil and at <= from and at >= to
end

-- The levels a row speaks about, loudest first.
function export.levelsOf(dynamics, row)
    local out = {}
    for _, level in ipairs(export.enabled(dynamics)) do
        if export.rowCovers(dynamics, row, level) then out[#out + 1] = level end
    end
    return out
end

-- Whether the map's velocities follow its main CC -- the first CC row -- rather than
-- carrying numbers of their own. For a library where the two were recorded to mean the
-- same thing, which is one set of numbers to keep right instead of two.
function export.velocityLinked(dynamics)
    return (dynamics and dynamics.linkVelocity) and true or false
end

function export.setVelocityLinked(dynamics, on)
    if dynamics then dynamics.linkVelocity = on and true or nil end
    return dynamics
end

-- A row's number for a level, or nil where it says nothing about it.
--
-- A linked velocity row answers with the main CC's number wherever that row has one, and
-- with its own only where the main CC says nothing about the level.
function export.valueFor(dynamics, row, level)
    if not export.rowCovers(dynamics, row, level) then return nil end
    if row.kind == "velocity" and export.velocityLinked(dynamics) then
        local main = export.ccRows(dynamics)[1]
        local linked = main and export.valueFor(dynamics, main, level)
        if linked then return linked end
    end
    local value = row.values and row.values[level]
    if type(value) ~= "number" then return nil end
    return math.floor(value + 0.5)
end

function export.setValue(dynamics, row, level, value)
    if not row then return dynamics end
    row.values = row.values or {}
    if value == nil then
        row.values[level] = nil
    else
        value = math.floor(tonumber(value) or 0)
        if value < 0 then value = 0 end
        if value > 127 then value = 127 end
        row.values[level] = value
    end
    return dynamics
end

-- Spread a row's numbers evenly across the levels it covers, between two ends.
--
-- What the "even" button does, and what a new row starts as. Even rather than curved because
-- a curve is a guess about the library and the numbers are there to be typed over; a row of
-- one level gets the loud end, since a span of one has no spread.
function export.spread(dynamics, row, low, high)
    if not row then return dynamics end
    local levels = export.levelsOf(dynamics, row)
    low = math.floor(tonumber(low) or 0)
    high = math.floor(tonumber(high) or 127)
    row.values = row.values or {}
    if #levels == 1 then
        row.values[levels[1]] = high
        return dynamics
    end
    -- levels is loudest first, so the last one gets the low end.
    for i, level in ipairs(levels) do
        local t = (#levels - i) / (#levels - 1)
        row.values[level] = math.floor(low + (high - low) * t + 0.5)
    end
    return dynamics
end

-- A CC row the map does not have yet. Answers nil where it already has that CC, so a caller
-- can say so rather than ending up with two rows nobody can tell apart.
function export.addCC(dynamics, cc)
    dynamics = dynamics or export.defaults()
    dynamics.rows = dynamics.rows or {}
    cc = math.floor(tonumber(cc) or 1)
    for _, row in ipairs(dynamics.rows) do
        if row.kind == "cc" and row.cc == cc then return nil end
    end
    local row = { kind = "cc", cc = cc,
                  from = export.LEVELS[#export.LEVELS], to = export.LEVELS[1], values = {} }
    dynamics.rows[#dynamics.rows + 1] = row
    export.spread(dynamics, row, 0, 127)
    return dynamics, row
end

-- A row goes. The velocity row does not: it is the one every library has.
function export.removeRow(dynamics, row)
    if not dynamics or not row or row.kind == "velocity" then return dynamics end
    for i = #(dynamics.rows or {}), 1, -1 do
        if dynamics.rows[i] == row then table.remove(dynamics.rows, i) end
    end
    return dynamics
end

--------------------------------------------------------------------------------
-- Reading a number back as a level
--------------------------------------------------------------------------------
--
-- The direction that matters for generating markings: a CC lane holds 64, and the question
-- is what to write above the staff.
--
-- Nearest value wins, which puts the boundary between two levels halfway between their
-- numbers. That is symmetric -- the same reading whichever end you come from -- and it is
-- what somebody means by "CC1=64 is mf": 64 is mf, 63 is still mf, and the line is wherever
-- mf and mp meet.

-- The level a row reads a value as, with how far off it was. Nil where the row says nothing.
function export.levelFor(dynamics, row, value)
    value = tonumber(value)
    if value == nil then return nil end
    local best, bestGap
    for _, level in ipairs(export.levelsOf(dynamics, row)) do
        local at = export.valueFor(dynamics, row, level)
        if at then
            local gap = math.abs(at - value)
            -- Strictly less, so two levels sharing a number answer as the louder of them --
            -- which is the one further up the list and the one already found.
            if bestGap == nil or gap < bestGap then best, bestGap = level, gap end
        end
    end
    return best, bestGap
end

-- What a reading of the instrument means, all its rows together.
--
-- `reading` is what each row had at a moment: { velocity = 96, cc = { [1] = 64, [11] = 20 } }.
--
-- Velocity is its own answer and the CC rows vote. A library driven by CC1 and CC11 is
-- driven by both, so where two CC rows cover a level the louder reading wins -- CC11 sitting
-- at the bottom of its span while CC1 is high is the quiet end of a loud dynamic, not a
-- quiet dynamic. Velocity only answers where no CC row did, because a library that listens
-- to a CC lane is not listening to velocity.
--
-- Answers the level and which row said it, so a caller can say why.
function export.levelFromReading(dynamics, reading)
    local loudest, by
    for _, row in ipairs(export.ccRows(dynamics)) do
        local value = reading and reading.cc and reading.cc[row.cc]
        if value ~= nil then
            local level = export.levelFor(dynamics, row, value)
            if level and (loudest == nil or export.louder(level, loudest)) then
                loudest, by = level, row
            end
        end
    end
    if loudest then return loudest, by end

    local velocity = export.velocityRow(dynamics)
    if velocity and reading and reading.velocity ~= nil then
        local level = export.levelFor(dynamics, velocity, reading.velocity)
        if level then return level, velocity end
    end
    return nil
end

--------------------------------------------------------------------------------
-- The other direction
--------------------------------------------------------------------------------

-- What a level should be played as: a number per row.
--
-- The import direction -- a score says mf, and this is what to write into the lanes. The
-- same table the Dorico importer builds by hand, off the map's own numbers where it has any.
function export.readingFor(dynamics, level)
    local out = { cc = {} }
    for _, row in ipairs(export.ccRows(dynamics)) do
        local value = export.valueFor(dynamics, row, level)
        if value then out.cc[row.cc] = value end
    end
    local velocity = export.velocityRow(dynamics)
    if velocity then out.velocity = export.valueFor(dynamics, velocity, level) end
    return out
end

--------------------------------------------------------------------------------
-- The accents
--------------------------------------------------------------------------------
--
-- fp, sfz and the rest are not levels. A level is where the instrument is until the score
-- says otherwise; an accent is something that happens at one place and is then over. So
-- each is a small shape rather than a number: what it hits, how long that is held, how long
-- it takes to fall away, and where it ends up.
--
--   hit     a level ("f"), or "+2" for that many levels above where the part is standing --
--           and "+0.5", "+1.5" or "+2.5" for halfway between two of them
--   hold    beats the hit is held
--   fall    beats it takes to get from the hit to where it settles
--   settle  a level ("p"), "back" for where the part was standing, or "-2" for that many
--           levels under the hit
--   on      whether this instrument plays the marking at all
--
-- Stored under dynamics.accents, one small table per marking and only the keys somebody
-- changed. Anything not stored is the default below, so a map that has never been near
-- these plays them all by the defaults.

--
-- The last one is not a dynamic at all but the accent a score draws over a note -- the > --
-- which is the same kind of thing said a different way: this note, harder, and then as
-- before. It is read off the notes and played by its rule like the rest.
export.NOTE_ACCENT = "accent"
export.ACCENTS = { "fp", "sfp", "sfz", "sf", "fz", "sffz", "rfz", "rf", export.NOTE_ACCENT }

-- What a marking is called where a person reads it.
function export.accentLabel(token)
    if token == export.NOTE_ACCENT then return "> (accent on a note)" end
    return tostring(token)
end

export.ACCENT_DEFAULTS = {
    fp   = { on = true, hit = "f",  hold = 0.25, fall = 0.5,  settle = "p" },
    sfp  = { on = true, hit = "+2", hold = 0.25, fall = 0.5,  settle = "p" },
    sfz  = { on = true, hit = "+1", hold = 0.25, fall = 0.25, settle = "back" },
    sf   = { on = true, hit = "+1", hold = 0.25, fall = 0.25, settle = "back" },
    fz   = { on = true, hit = "+1", hold = 0.25, fall = 0.25, settle = "back" },
    sffz = { on = true, hit = "+2", hold = 0.25, fall = 0.25, settle = "back" },
    rfz  = { on = true, hit = "+1", hold = 0.5,  fall = 0.5,  settle = "back" },
    rf   = { on = true, hit = "+1", hold = 0.5,  fall = 0.5,  settle = "back" },
    -- onLegato and onShort: whether it is played on a note under a slur, and on a
    -- staccato one. A legato patch often has no attack to push and a short one may be all
    -- attack already, so each can be left out on its own.
    accent = { on = true, hit = "+1", hold = 0.25, fall = 0.25, settle = "back",
               onLegato = true, onShort = true },
}

-- What a hit and a settle can be set to, in the order a menu offers them. A hit can go half
-- a level up as well: halfway between the two levels' numbers, for an accent that should be
-- heard without being a whole dynamic louder.
export.ACCENT_HITS = { "+0.5", "+1", "+1.5", "+2", "+2.5", "+3",
                       "fff", "ff", "f", "mf", "mp", "p", "pp", "ppp" }
export.ACCENT_SETTLES = { "back", "-1", "-2", "-3", "fff", "ff", "f", "mf", "mp", "p", "pp", "ppp" }

-- A choice as the menus spell it. The json a script is saved with reads "+2" back as the
-- number 2 and "-1" as -1, and a rule holding a number would be no choice at all -- the
-- accent would hit where the part already is -- so a number is put back into words here.
function export.accentChoice(choice)
    if type(choice) ~= "number" then return choice end
    local text = choice == math.floor(choice) and string.format("%d", choice)
        or string.format("%g", choice)
    return choice > 0 and ("+" .. text) or text
end

-- The same, as a person reads them.
function export.accentChoiceLabel(choice)
    choice = tostring(export.accentChoice(choice) or "")
    if choice == "back" then return "back where it was" end
    local up = choice:match("^%+(%d+%.?%d*)$")
    if up then return up .. (up == "1" and " level up" or up == "0.5" and " level up" or " levels up") end
    local down = choice:match("^%-(%d+)$")
    if down then return down .. (down == "1" and " level under" or " levels under") end
    return export.LABELS[choice] or choice
end

function export.isAccent(token)
    return export.ACCENT_DEFAULTS[tostring(token or ""):lower()] ~= nil
end

-- The rule a marking is played by: the map's own where it has said, the default for
-- everything it has not. Always a whole rule, and a fresh table -- changing what comes back
-- changes nothing.
function export.accentRule(dynamics, token)
    token = tostring(token or ""):lower()
    local default = export.ACCENT_DEFAULTS[token]
    if not default then return nil end
    local own = dynamics and type(dynamics.accents) == "table" and dynamics.accents[token]
    local rule = {}
    for key, value in pairs(default) do
        local mine = nil
        if type(own) == "table" then mine = own[key] end
        if mine == nil then mine = value end
        if key == "hit" or key == "settle" then mine = export.accentChoice(mine) end
        rule[key] = mine
    end
    return rule
end

-- Whether the map has said anything about its accents itself.
function export.accentsSet(dynamics)
    local accents = dynamics and dynamics.accents
    if type(accents) ~= "table" then return false end
    for _, own in pairs(accents) do
        if type(own) == "table" and next(own) ~= nil then return true end
    end
    return false
end

-- One key of one rule. Setting it to what the default already says stores nothing, so a
-- rule dragged away and back again is a rule that was never touched.
function export.setAccent(dynamics, token, key, value)
    token = tostring(token or ""):lower()
    local default = export.ACCENT_DEFAULTS[token]
    if not dynamics or not default or default[key] == nil then return dynamics end
    if key == "hold" or key == "fall" then
        value = tonumber(value) or 0
        if value < 0 then value = 0 end
    elseif type(default[key]) == "boolean" then
        value = value and true or false
    end
    dynamics.accents = dynamics.accents or {}
    local own = dynamics.accents[token] or {}
    if value == default[key] then own[key] = nil else own[key] = value end
    dynamics.accents[token] = next(own) ~= nil and own or nil
    if next(dynamics.accents) == nil then dynamics.accents = nil end
    return dynamics
end

function export.resetAccents(dynamics)
    if dynamics then dynamics.accents = nil end
    return dynamics
end

return export
